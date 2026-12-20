/*
 * The host test of a Swift program's standard output: the runtime's own output.swift
 * (Runtime/Swift/), compiled for macOS, with a console that records each request, can take less than it was
 * given and can refuse one.
 *
 * Usage: swift-output-test <banner>   (the line `version` prints, without its line feed;
 *        `make test-swift-apps` takes it from SystemIdentity.swift)
 *
 * The runtime's state is a program's, fresh at every launch, so each case runs in a process of its
 * own. Prints "SWIFT OUTPUT TEST: ok <case>", or "FAIL <case>: <what differs>", one line per case, and
 * exits 0 only when every case is ok.
 */

#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#include "output.h"

/* The buffer's size, for the cases on its boundary. */
#define SIZE OUTPUT_BUFFER_SIZE

/* More than any case writes, in requests and in bytes. */
#define MAX_REQUESTS 8
#define MAX_BYTES (4 * SIZE)

/* What the console answers to the request it fails: a fixed value, or one more than it was given. */
enum answer { ALL, REFUSED, NOTHING, ONE_OVER, READER_GONE };

/* How many bytes of a request the console takes in the cases about short writes: a buffer needs four. */
#define PART 300

/* MARK: - The console */

static unsigned long lengths[MAX_REQUESTS];
static int request_count;
static char written[MAX_BYTES];
static unsigned long written_length;

/* The request that fails, counted from 0, and how; every other one is taken whole. */
static int failing_request;
static enum answer failure = ALL;

/* How many bytes the console takes of one request at most. */
static unsigned long request_limit = MAX_BYTES;

long output_write(const char *bytes, unsigned long length) {
    int request = request_count;

    if (request < MAX_REQUESTS) {
        lengths[request] = length;
    }

    request_count += 1;

    if (failure != ALL && request == failing_request) {
        switch (failure) {
        case REFUSED: return -2;
        case NOTHING: return 0;
        case READER_GONE: return OUTPUT_READER_GONE;
        default: return (long)length + 1;
        }
    }

    unsigned long taken = length < request_limit ? length : request_limit;

    if (written_length + taken <= MAX_BYTES) {
        memcpy(written + written_length, bytes, taken);
        written_length += taken;
    }

    return (long)taken;
}

/* How many requests the program has made when it is to be ended without a reader; -1 when it is not. */
static int requests_at_stop = -1;

void output_stop(int status) {
    if (status == OUTPUT_READER_GONE_STATUS && request_count == requests_at_stop) {
        _exit(0);
    }

    printf("ended with %d after %d requests", status, request_count);
    fflush(stdout);
    _exit(1);
}

/* MARK: - Printing and checking, in a case's process */

/* What the program printed, which the console must have been handed. */
static char printed[MAX_BYTES];
static unsigned long printed_length;

/* Prints `byte`, which must be accepted. */
static void print_byte(int byte) {
    int result = putchar(byte);

    if (result != (unsigned char)byte) {
        printf("putchar(%d) returned %d", byte, result);
        fflush(stdout);
        _exit(1);
    }

    printed[printed_length] = (char)byte;
    printed_length += 1;
}

static void print_text(const char *text) {
    for (; *text != 0; text += 1) {
        print_byte((unsigned char)*text);
    }
}

/* Prints `count` bytes, none a line feed, in a sequence whose period no buffer is a multiple of. */
static void print_filler(int count) {
    for (int index = 0; index < count; index += 1) {
        print_byte('!' + index % 89);
    }
}

/* Says what differs and ends the case, unless the two numbers are equal. */
static void expect(const char *what, long actual, long expected) {
    if (actual != expected) {
        printf("%s: %ld, not %ld", what, actual, expected);
        fflush(stdout);
        _exit(1);
    }
}

/* Requires exactly these `count` requests so far. */
static void expect_requests(const char *when, int count, const unsigned long *expected) {
    expect(when, request_count, count);

    for (int index = 0; index < count; index += 1) {
        expect(when, (long)lengths[index], (long)expected[index]);
    }
}

#define REQUESTS(when, ...)                                                                        \
    do {                                                                                           \
        const unsigned long expected[] = {__VA_ARGS__};                                            \
        expect_requests(when, sizeof expected / sizeof expected[0], expected);                     \
    } while (0)

#define NO_REQUESTS(when) expect(when, request_count, 0)

/* Ends the program with 0 and requires that all it printed was delivered, once and in order. */
static void finish_well(void) {
    expect("status", output_finish(0), 0);
    expect("bytes delivered", (long)written_length, (long)printed_length);
    expect("bytes that differ", memcmp(written, printed, printed_length) != 0, 0);
}

/* MARK: - The cases */

static const char *banner;

static void empty_program(void) {
    finish_well();
    NO_REQUESTS("requests of an empty program");
}

static void version_line(void) {
    print_text(banner);
    print_text("\n");
    REQUESTS("requests for the banner", strlen(banner) + 1);
    finish_well();
    REQUESTS("requests after the exit", strlen(banner) + 1);
}

static void lines_and_a_tail(void) {
    print_text("ab");
    NO_REQUESTS("requests before a line feed");
    print_text("cd\n\n");
    REQUESTS("requests at each line feed", 5, 1);
    print_text("ef");
    finish_well();
    REQUESTS("requests with the tail at exit", 5, 1, 2);
}

static void one_below_a_buffer(void) {
    print_filler(SIZE - 1);
    NO_REQUESTS("requests before the buffer is full");
    finish_well();
    REQUESTS("requests with the tail at exit", SIZE - 1);
}

static void one_buffer(void) {
    print_filler(SIZE);
    REQUESTS("requests at a full buffer", SIZE);
    finish_well();
    REQUESTS("requests after the exit", SIZE);
}

static void one_above_a_buffer(void) {
    print_filler(SIZE + 1);
    REQUESTS("requests at a full buffer", SIZE);
    finish_well();
    REQUESTS("requests with the tail at exit", SIZE, 1);
}

static void line_feed_in_the_last_place(void) {
    print_filler(SIZE - 1);
    print_text("\n");
    REQUESTS("requests at a line feed that fills the buffer", SIZE);
    finish_well();
    REQUESTS("requests after the exit", SIZE);
}

static void two_buffers_and_a_byte(void) {
    print_filler(2 * SIZE + 1);
    REQUESTS("requests at each full buffer", SIZE, SIZE);
    finish_well();
    REQUESTS("requests with the tail at exit", SIZE, SIZE, 1);
}

static void character_across_the_boundary(void) {
    print_filler(SIZE - 1);
    print_text("\xC3\xA9\n");
    REQUESTS("requests around a split character", SIZE, 2);
    finish_well();
}

static void every_byte(void) {
    for (int byte = 0; byte < 256; byte += 1) {
        print_byte(byte);
    }

    finish_well();
}

static void only_the_low_byte(void) {
    expect("putchar of a wide value", putchar(0x1FF), 0xFF);
    expect("putchar of a negative value", putchar(-1), 0xFF);
    output_finish(0);
    expect("first byte", (unsigned char)written[0], 0xFF);
}

static void nonzero_status(void) {
    print_text("x");
    expect("status", output_finish(7), 7);
    REQUESTS("requests with the tail at exit", 1);
}

/* Once output is lost, every later byte is refused and nothing more is written. */
static void expect_silence(int requests) {
    expect("putchar after a failure", putchar('y') < 0, 1);
    expect("putchar of a line feed after a failure", putchar('\n') < 0, 1);
    expect("requests after a failure", request_count, requests);
}

static void failure_at_a_line_feed(void) {
    print_text("x");
    expect("putchar of the line feed that fails", putchar('\n') < 0, 1);
    expect_silence(1);
    expect("status after a failed line", output_finish(0), OUTPUT_FAILURE_STATUS);
    expect("requests at exit after a failure", request_count, 1);
}

static void exit_after_a_failed_line(void) {
    print_text("x");
    putchar('\n');
    expect("status", output_finish(0), OUTPUT_FAILURE_STATUS);
}

static void failure_at_a_full_buffer(void) {
    print_filler(SIZE - 1);
    expect("putchar of the byte that fills the buffer", putchar('x') < 0, 1);
    expect_silence(1);
    expect("status after a failed buffer", output_finish(0), OUTPUT_FAILURE_STATUS);
    expect("requests at exit after a failure", request_count, 1);
}

static void failure_at_exit(void) {
    print_text("x");
    expect("status after a failed tail", output_finish(0), OUTPUT_FAILURE_STATUS);
    expect("requests at exit", request_count, 1);
}

static void failure_keeps_a_nonzero_status(void) {
    print_text("x");
    expect("status", output_finish(7), 7);
}

static void failure_after_a_good_line(void) {
    failing_request = 1;
    print_text("good\n");
    putchar('x');
    expect("putchar of the line feed that fails", putchar('\n') < 0, 1);
    expect_silence(2);
    expect("status after a later failure", output_finish(0), OUTPUT_FAILURE_STATUS);
}

static void short_writes(void) {
    request_limit = PART;
    print_filler(SIZE);
    REQUESTS("requests for a buffer taken in parts", SIZE, SIZE - PART, SIZE - 2 * PART, SIZE - 3 * PART);
    print_text("x\n");
    finish_well();
}

static void short_writes_at_exit(void) {
    request_limit = PART;
    print_filler(PART + 1);
    finish_well();
    REQUESTS("requests for a tail taken in parts", PART + 1, 1);
}

static void failure_after_a_short_write(void) {
    request_limit = PART;
    failing_request = 1;
    print_filler(SIZE - 1);
    expect("putchar of the byte that fills the buffer", putchar('x') < 0, 1);
    REQUESTS("requests until the failure", SIZE, SIZE - PART);
    expect_silence(2);
    expect("bytes taken", (long)written_length, PART);
    expect("status", output_finish(0), OUTPUT_FAILURE_STATUS);
}

/* Without a reader the program does not get back from the call that learns of it. */
static void expect_the_end(int requests) {
    requests_at_stop = requests;
}

static void no_reader_at_a_line_feed(void) {
    print_text("x");
    expect_the_end(1);
    putchar('\n');
    expect("programs that went on", 1, 0);
}

static void no_reader_after_a_short_write(void) {
    request_limit = PART;
    failing_request = 1;
    print_filler(SIZE - 1);
    expect_the_end(2);
    putchar('x');
    expect("programs that went on", 1, 0);
}

static void no_reader_before_input(void) {
    print_text("x");
    expect_the_end(1);
    output_flush();
    expect("programs that went on", 1, 0);
}

static void no_reader_at_exit(void) {
    print_text("x");
    expect("status", output_finish(0), OUTPUT_READER_GONE_STATUS);
    expect("requests at exit", request_count, 1);
}

static void no_reader_keeps_a_nonzero_status(void) {
    print_text("x");
    expect("status", output_finish(7), 7);
}

static void no_reader_and_nothing_to_write(void) {
    output_lose();
    expect("status", output_finish(0), OUTPUT_FAILURE_STATUS);
    NO_REQUESTS("requests of a program that prints nothing");
}

/* MARK: - Running them */

static int failures;

/* Runs `body` in a process of its own, with the console answering its failing request with `answer`. */
static void run(const char *name, const char *answer_name, enum answer answer, void (*body)(void)) {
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
        failure = answer;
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
        printf("SWIFT OUTPUT TEST: ok %s%s\n", name, answer_name);
    } else {
        failures += 1;
        printf("SWIFT OUTPUT TEST: FAIL %s%s: %s\n", name, answer_name, length > 0 ? difference : "it crashed");
    }
}

int main(int argument_count, char **arguments) {
    static const struct {
        const char *name;
        enum answer answer;
    } answers[] = {
        {", refused", REFUSED}, {", nothing taken", NOTHING}, {", one byte over", ONE_OVER},
    };

    if (argument_count != 2 || arguments[1][0] == 0) {
        fprintf(stderr, "usage: swift-output-test <banner>\n");
        return 2;
    }

    banner = arguments[1];
    run("an empty program", "", ALL, empty_program);
    run("the version line", "", ALL, version_line);
    run("lines and a tail", "", ALL, lines_and_a_tail);
    run("one byte below a buffer", "", ALL, one_below_a_buffer);
    run("one buffer", "", ALL, one_buffer);
    run("one byte above a buffer", "", ALL, one_above_a_buffer);
    run("a line feed in the last place", "", ALL, line_feed_in_the_last_place);
    run("two buffers and a byte", "", ALL, two_buffers_and_a_byte);
    run("a character across the boundary", "", ALL, character_across_the_boundary);
    run("every byte", "", ALL, every_byte);
    run("only the low byte", "", ALL, only_the_low_byte);
    run("a nonzero status", "", ALL, nonzero_status);
    run("short writes", "", ALL, short_writes);
    run("short writes at exit", "", ALL, short_writes_at_exit);
    run("no reader at a line feed", "", READER_GONE, no_reader_at_a_line_feed);
    run("no reader after a short write", "", READER_GONE, no_reader_after_a_short_write);
    run("no reader before input", "", READER_GONE, no_reader_before_input);
    run("no reader at exit", "", READER_GONE, no_reader_at_exit);
    run("no reader with a nonzero status", "", READER_GONE, no_reader_keeps_a_nonzero_status);
    run("no reader and nothing to write", "", READER_GONE, no_reader_and_nothing_to_write);

    for (size_t index = 0; index < sizeof answers / sizeof answers[0]; index += 1) {
        enum answer answer = answers[index].answer;
        const char *name = answers[index].name;

        run("a failure at a line feed", name, answer, failure_at_a_line_feed);
        run("the exit after a failed line", name, answer, exit_after_a_failed_line);
        run("a failure at a full buffer", name, answer, failure_at_a_full_buffer);
        run("a failure at exit", name, answer, failure_at_exit);
        run("a failure with a nonzero status", name, answer, failure_keeps_a_nonzero_status);
        run("a failure after a good line", name, answer, failure_after_a_good_line);
        run("a failure after a short write", name, answer, failure_after_a_short_write);
    }

    if (failures > 0) {
        printf("SWIFT OUTPUT TEST: %d failed\n", failures);
        return 1;
    }

    printf("SWIFT OUTPUT TEST: passed\n");
    return 0;
}
