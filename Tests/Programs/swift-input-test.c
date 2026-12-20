/*
 * The host test of a Swift program's standard input: the runtime's own input.swift (Runtime/Swift/),
 * compiled for macOS, with an input that answers each read from a script.
 *
 * The runtime's state is a program's, fresh at every launch, so each case runs in a process of its
 * own. Prints "SWIFT INPUT TEST: ok <case>", or "FAIL <case>: <what differs>", one line per case, and
 * exits 0 only when every case is ok.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#include "input.h"

/* How many bytes the runtime asks for at once: all a pipe holds. */
#define READ_LIMIT 1024

/* How many bytes the kernel gives at once of a console's input. */
#define CONSOLE_READ_LIMIT 64

/* The longest line the console's editor delivers, without its line feed. */
#define LONGEST_LINE 80

/* MARK: - The input */

/* One answer to a read: `bytes`, or `code` without them. After the last one the input has ended. */
struct answer {
    const char *bytes;
    long code;
};

static const struct answer *script;
static int answer_count;
static int read_count;

/* What the runtime did besides reading. */
static int flush_count;
static int flushes_at_last_read;
static int loss_count;

/* Says what differs and ends the case, unless the two numbers are equal. */
static void expect(const char *what, long actual, long expected) {
    if (actual != expected) {
        printf("%s: %ld, not %ld", what, actual, expected);
        fflush(stdout);
        _exit(1);
    }
}

long input_read(unsigned char *buffer, unsigned long length) {
    int index = read_count;

    expect("bytes asked for", (long)length, READ_LIMIT);
    expect("flushes before a read", flush_count, flushes_at_last_read + 1);
    flushes_at_last_read = flush_count;
    read_count += 1;

    if (index >= answer_count) {
        return 0;
    }

    if (script[index].bytes == NULL) {
        return script[index].code;
    }

    size_t count = strlen(script[index].bytes);
    expect("a scripted answer fits", count <= length, 1);
    memcpy(buffer, script[index].bytes, count);
    return (long)count;
}

int output_flush(void) {
    flush_count += 1;
    return 0;
}

void output_lose(void) {
    loss_count += 1;
}

/* MARK: - Reading and checking, in a case's process */

#define SCRIPT(...)                                                                                \
    do {                                                                                           \
        static const struct answer answers[] = {__VA_ARGS__};                                      \
        script = answers;                                                                          \
        answer_count = sizeof answers / sizeof answers[0];                                         \
    } while (0)

typedef long read_function(unsigned char **line);

/* Reads a line through `read`, which must be exactly `text`, and releases it as `readLine` does. */
static void expect_line(read_function *read, const char *text) {
    unsigned char *line = NULL;
    long count = read(&line);

    expect("bytes in a line", count, (long)strlen(text));
    expect("bytes that differ", memcmp(line, text, (size_t)count) != 0, 0);
    free(line);
}

/* Reads through `read`, which must return `code` and leave no line. */
static void expect_no_line(read_function *read, long code) {
    unsigned char *line = NULL;

    expect("a read without a line", read(&line), code);
    expect("a line was left", line != NULL, 0);
}

/* MARK: - The cases */

static void lines_one_by_one(void) {
    SCRIPT({"Ada\n", 0}, {"\n", 0});
    expect_line(swift_stdlib_readLine_stdin, "Ada\n");
    expect_line(swift_stdlib_readLine_stdin, "\n");
    expect("reads", read_count, 2);
}

static void several_lines_in_one_read(void) {
    SCRIPT({"one\ntwo\nthr", 0}, {"ee\n", 0});
    expect_line(swift_stdlib_readLine_stdin, "one\n");
    expect_line(swift_stdlib_readLine_stdin, "two\n");
    expect("reads for the lines at hand", read_count, 1);
    expect_line(swift_stdlib_readLine_stdin, "three\n");
    expect("reads", read_count, 2);
}

static void longest_line(void) {
    static char start[CONSOLE_READ_LIMIT + 1], rest[LONGEST_LINE - CONSOLE_READ_LIMIT + 2];
    static char whole[LONGEST_LINE + 2];

    memset(whole, 'x', LONGEST_LINE);
    whole[LONGEST_LINE] = '\n';
    memcpy(start, whole, CONSOLE_READ_LIMIT);
    memcpy(rest, whole + CONSOLE_READ_LIMIT, LONGEST_LINE - CONSOLE_READ_LIMIT + 1);
    SCRIPT({start, 0}, {rest, 0});
    expect_line(swift_stdlib_readLine_stdin, whole);
}

/* A whole pipe of three-byte lines in one read, which ends inside the last of them. */
static void full_read_of_short_lines(void) {
    static char lines[READ_LIMIT + 1];
    const int whole_lines = READ_LIMIT / 3;

    for (int index = 0; index < READ_LIMIT; index += 1) {
        lines[index] = index % 3 == 2 ? '\n' : (char)('a' + index % 23);
    }

    SCRIPT({lines, 0}, {"z\nlast", 0});

    for (int line = 0; line < whole_lines; line += 1) {
        char expected[4] = {lines[3 * line], lines[3 * line + 1], '\n', 0};
        expect_line(input_line, expected);
    }

    expect("reads for the lines at hand", read_count, 1);
    char split[4] = {lines[READ_LIMIT - 1], 'z', '\n', 0};
    expect_line(input_line, split);
    expect_line(input_line, "last");
    expect_no_line(input_line, 0);
}

static void line_longer_than_several_reads(void) {
    static char part[READ_LIMIT + 1], whole[3 * READ_LIMIT + 2];

    memset(part, 'x', READ_LIMIT);
    memset(whole, 'x', 3 * READ_LIMIT);
    whole[3 * READ_LIMIT] = '\n';
    SCRIPT({part, 0}, {part, 0}, {part, 0}, {"\nnext\n", 0});
    expect_line(input_line, whole);
    expect_line(input_line, "next\n");
}

static void byte_by_byte(void) {
    SCRIPT({"a", 0}, {"b", 0}, {"\n", 0});
    expect_line(swift_stdlib_readLine_stdin, "ab\n");
    expect("reads", read_count, 3);
}

static void end_again_and_again(void) {
    expect_no_line(swift_stdlib_readLine_stdin, -1);
    expect_no_line(swift_stdlib_readLine_stdin, -1);
    expect_no_line(input_line, 0);
    expect("losses at a clean end", loss_count, 0);
}

static void last_line_without_a_feed(void) {
    SCRIPT({"one\ntail", 0});
    expect_line(swift_stdlib_readLine_stdin, "one\n");
    expect_line(swift_stdlib_readLine_stdin, "tail");
    expect_no_line(swift_stdlib_readLine_stdin, -1);
    expect("losses", loss_count, 0);
}

static void refusal_is_remembered(void) {
    SCRIPT({NULL, INPUT_UNAVAILABLE});
    expect_no_line(swift_stdlib_readLine_stdin, -1);
    expect("losses after a hidden refusal", loss_count, 1);
}

static void refusal_reaches_a_caller_that_asks(void) {
    SCRIPT({NULL, INPUT_UNAVAILABLE}, {NULL, INPUT_LINE_DISCARDED}, {"next\n", 0});
    expect_no_line(input_line, INPUT_UNAVAILABLE);
    expect_no_line(input_line, INPUT_LINE_DISCARDED);
    expect_line(input_line, "next\n");
    expect("losses the caller knows of", loss_count, 0);
}

static void refusal_drops_an_unfinished_line(void) {
    SCRIPT({"one\nha", 0}, {NULL, INPUT_LINE_DISCARDED}, {"next\n", 0});
    expect_line(input_line, "one\n");
    expect_no_line(input_line, INPUT_LINE_DISCARDED);
    expect_line(input_line, "next\n");
}

/* MARK: - Running them */

static int failures;

/* Runs `body` in a process of its own. */
static void run(const char *name, void (*body)(void)) {
    int output[2];
    char difference[256] = "";
    size_t length = 0;
    ssize_t count;
    int status = -1;

    fflush(stdout);

    if (pipe(output) != 0) {
        perror("pipe");
        _exit(2);
    }

    pid_t child = fork();

    if (child == 0) {
        dup2(output[1], STDOUT_FILENO);
        close(output[0]);
        body();
        _exit(0);
    }

    close(output[1]);

    while (length < sizeof difference - 1
           && (count = read(output[0], difference + length, sizeof difference - 1 - length)) > 0) {
        length += (size_t)count;
    }

    close(output[0]);

    if (child > 0 && waitpid(child, &status, 0) == child && status == 0) {
        printf("SWIFT INPUT TEST: ok %s\n", name);
    } else {
        failures += 1;
        printf("SWIFT INPUT TEST: FAIL %s: %s\n", name, length > 0 ? difference : "it crashed");
    }
}

int main(void) {
    run("lines one by one", lines_one_by_one);
    run("several lines in one read", several_lines_in_one_read);
    run("the longest line", longest_line);
    run("a line byte by byte", byte_by_byte);
    run("a full read of short lines", full_read_of_short_lines);
    run("a line longer than several reads", line_longer_than_several_reads);
    run("the end, again and again", end_again_and_again);
    run("a last line without a feed", last_line_without_a_feed);
    run("a refusal is remembered", refusal_is_remembered);
    run("a refusal reaches a caller that asks", refusal_reaches_a_caller_that_asks);
    run("a refusal drops an unfinished line", refusal_drops_an_unfinished_line);
    printf("SWIFT INPUT TEST: %s\n", failures == 0 ? "passed" : "failed");
    return failures == 0 ? 0 : 1;
}
