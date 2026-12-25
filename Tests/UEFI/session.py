"""Check rollback and resource return through the real firmware serial port."""
from pathlib import Path
import re
import runpy
import socket
import subprocess
import sys
import tempfile
import time

terminal = runpy.run_path("Tests/UEFI/terminal.py")
product = terminal["product"]
check = product["check"]
prompt = product["prompt"]
prefix = product["name"] + ": "
stopped = prefix + "session stopped\n"
fallback = prefix + "terminal unavailable, serial only\n"

# The fixture's ordinary machine, and one whose memory backs all 32,768 thread stacks with room to spare.
# ShellCheck.capacityMemoryMiB tells the two apart.
ordinary, roomy = 128, 768


def reader(port):
    """A function that returns what comes up to a marker. What follows it waits for the next call."""
    pending = bytearray()

    def through(marker, step, timeout=8):
        deadline = time.monotonic() + timeout
        while marker.encode() not in pending:
            check(time.monotonic() < deadline, f"timeout at {step}: {pending[-1500:]!r}")
            try:
                chunk = port.recv(8192)
            except socket.timeout:
                continue
            check(chunk, f"serial ended at {step}: {pending[-1500:]!r}")
            pending.extend(chunk)
            # PL011 can deliver the prefix and reason in separate socket reads.
            # Keep the original deadline while collecting the complete failure line.
            if b"\n" in pending.partition(b"PANIC:")[2] or b"BOOT PASS" in pending:
                raise RuntimeError(f"{step}: {pending[-1500:]!r}")
        end = pending.index(marker.encode()) + len(marker.encode())
        result = pending[:end].decode(errors="replace").replace("\r\n", "\n")
        del pending[:end]
        check("PANIC:" not in result and "BOOT PASS" not in result, result[-1500:])
        return result

    return through


def finish(through):
    """The fixture compares what the kernel holds with the start, and says so only when it is the same."""
    end = through("live growth ", "port release") + through("\r\n", "heap accounting")
    check(end.startswith(prefix + "session released, reusable stack pages "), end)
    print(end, end="", flush=True)


def run_out_of_stacks(port, monitor, root):
    """Three times a command finds no thread stack free, and runs once one is returned. Then two commands."""
    through = reader(port)
    log = through(prompt, "capacity", 90)
    check("Memory: 768 MiB\n" in log, log[-1200:])
    reply = through("session stopped\r\n", "capacity stop", 30)
    version = f"version\n{product['banner']}\n{prompt}"
    refusal = f"version: not started: every thread stack slot is in use\n{prompt}"
    # A group of two is refused as a whole: with one stack, which the second command took, and with none.
    missing = ": not started: every thread stack slot is in use\n"
    groups = f"version{missing}{prompt}" + f"version{missing}count{missing}{prompt}"
    check(reply == (refusal + version) * 3 + groups + version + stopped, repr(reply))
    finish(through)


def exercise(port, monitor, root):
    through = reader(port)
    probes = ("unlisted", "malformed", "no launch", "no summary", "no power", "failed child", "busy", "pair", "partial",
              "blocked", "filled", "asked", "limit", "stop recovery", "exit")
    for index, case in enumerate(("interactive", "normal", "refused", "silent", "pressure", "stalled", "recovery", *probes, "early fault", "normal", "unready")):
        print(f"EFI session {index + 1} {case}", flush=True)
        if case in ("unready", "early fault"):
            log = through("session stopped\r\n", case)
            cause = "ready timeout" if case == "unready" else "ended before ready"
            diagnostic = prefix + f"shell startup failed: {cause}\n"
            check(log == prefix + "display online 640x480\n" + diagnostic + stopped, "shell readiness: " + log)
            continue
        log = through(prompt, case, 45 if index == 0 else 8)
        if case == "recovery":
            recover(port, through)
            continue
        if case in probes:
            check(log.startswith(prefix + "display online 640x480\n") and log.endswith("Keyboard: VirtIO\n" + prompt), log)
            check_probe(case, through("session stopped\r\n", case + " stop"))
            continue
        check("Keyboard: VirtIO\n" in log and "Type help for commands.\n" in log, log[-1200:])
        if case in ("refused", "silent"):
            reason = "terminal unavailable" if case == "refused" else "terminal timeout"
            check(log.count(prefix + reason + ", serial only\n") == 1 and "Display: Serial only\n" in log, log)
        else:
            check(prefix + "display online 640x480\n" in log and "Display: 640x480\n" in log, log)
        if case == "interactive":
            interact(port, monitor, through, root)
            continue
        check(log.count(", serial only\n") == int(case in ("refused", "silent", "pressure")), log)
        if case == "pressure":
            check(fallback in log, "full terminal stream did not fall back")
        port.sendall(b"version\r")
        reply = through(prompt, case + " version")
        check(reply == f"version\n{product['banner']}\n{prompt}", repr(reply))
        if case == "stalled":
            check(through("serial only\r\n", "stalled surface") == fallback, "missing stall diagnostic")
        if index == 1:
            # One paste crosses the 64-byte boundary. No printable prefix may execute.
            line = "shutdown" + "x" * 73
            port.sendall((line + "\b\r\n").encode())
            reply = through(prompt, "overflow")
            check(reply == line[:80] + "\nCommand too long.\n" + prompt, "overflow accepted: " + repr(reply))
            port.sendall(b"version\rhelp\r")
            reply = through(prompt, "first pasted command")
            check(reply == f"version\n{product['banner']}\n{prompt}", repr(reply))
            reply = through(prompt, "second pasted command")
            check(reply.startswith("help\nhelp      List commands\n"), repr(reply))
            # Twelve empty lines produce 24 replies, more than the 16 slots in the outbox.
            port.sendall(b"\r" * 12)
            for number in range(12):
                reply = through(prompt, f"prompt {number + 1} under backpressure")
                check(reply == "\n" + prompt, repr(reply))
        port.sendall(b"shutdown\rhelp\r")
        reply = through("session stopped\r\n", case + " stop")
        check(reply == "shutdown\nPowering off\n" + stopped, "output after shutdown: " + repr(reply))
    finish(through)


def interact(port, monitor, through, root):
    """Run foreground programs through one prompt: answers, pastes, Ctrl+C, Ctrl+D and lost input."""
    version = f"version\n{product['banner']}\n{prompt}"
    question = "greet\nWhat is your name?\n"

    def send(text):
        port.sendall(text.encode())

    def expect(step, reply, marker=prompt):
        result = through(marker, step)
        check(result == reply, f"{step}: {result!r}, not {reply!r}")

    def press(*keys):
        for key in keys:
            monitor.sendall(f"sendkey {key} 20\n".encode())
            time.sleep(0.06)

    def shown(text):
        """Wait until the screen has a row that begins with the text."""
        frame = root / "frame.ppm"
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            frame.unlink(missing_ok=True)
            monitor.sendall(b"screendump frame.ppm\n")
            time.sleep(0.15)
            if frame.exists() and terminal["find_line"](
                    frame.read_bytes(), (640, 480), 16, text, terminal["text"]) is not None:
                return
        raise RuntimeError(f"not on the screen: {text!r}")

    def ask():
        send("greet\r")
        expect("question", question, "name?\r\n")

    # The catalog of this session, in its order, and no program outside it.
    send("help\r")
    commands = [*product["shipped"], ("reader", "Say what was read"), ("spinner", "Compute without end"),
                ("flooder", "Write without end"), ("objects", "Make and drop objects")]
    expect("help", f"help\n{product['help_text'](commands)}{prompt}")

    # Operands reach the program without their quotes, and a usage error keeps its status.
    for operands, name in (("Ada", "Ada"), ('"Ada Lovelace"', "Ada Lovelace"), ('""', "")):
        send(f"greet {operands}\r")
        expect("greet " + operands, f"greet {operands}\nHello, {name}!\n{prompt}")
    send("greet a b\r")
    expect("two operands", f"greet a b\nusage: greet [name]\ngreet: exited with 2\n{prompt}")

    # One paste holds a command, its answer and the next command.
    send("greet\r\nAda\r\nversion\r\n")
    expect("paste with an answer", f"{question}Ada\nHello, Ada!\n{prompt}")
    expect("command after the answer", version)

    # Each line feed arrives once its line has changed the owner of the input.
    ask()
    send("\nAda\r")
    expect("split line endings", f"Ada\nHello, Ada!\n{prompt}")
    send("\nversion\r")
    expect("command after a split ending", version)

    # A prompt without a line feed is seen before the answer.
    send("reader prompt\r")
    expect("prompt on an unfinished line", "reader prompt\nName: ", "Name: ")
    shown("Name: ")
    send("Bob\r")
    expect("answer on the same line", f"Bob\nhello Bob\n{prompt}")

    # The program's line is edited once, and the keyboard can finish what serial began.
    ask()
    send("Adx\x7f")
    expect("erased character", "Adx\b \b", "\b \b")
    press("a", "ret")
    expect("answer from both sources", f"a\nHello, Ada!\n{prompt}")
    ask()
    send("y" * 90 + "\r")
    expect("overlong answer", f"{'y' * 80}\nInput line too long.\ngreet: exited with 1\n{prompt}")

    # Typed lines are counted up to Ctrl+D, an unfinished one too. After a lost line there is no number.
    send("count\r")
    expect("count", "count\n", "count\r\n")
    send("one\r\rtail\x04")
    expect("count of typed lines", f"one\n\ntail3\n{prompt}")
    send("count\r")
    expect("second count", "count\n", "count\r\n")
    send("one\r" + "y" * 90 + "\r")
    expect("count after a lost line", f"one\n{'y' * 80}\nInput line too long.\ncount: exited with 1\n{prompt}")

    pipelines(send, expect, through, press)

    # Ctrl+D ends the input of the program alone, after what was typed.
    ask()
    send("\x04")
    expect("end before a name", prompt)
    send("reader echo\r")
    expect("reader", "reader echo\n", "echo\r\n")
    send("one\rtail\x04")
    expect("end after part of a line", f"one\n[one]\ntail[tail]\nended\n{prompt}")

    ask()
    press("ctrl-d")
    expect("end from the keyboard before a name", prompt)
    send("reader echo\r")
    expect("second reader", "reader echo\n", "echo\r\n")
    press("t", "a", "ctrl-d")
    expect("end from the keyboard after part of a line", f"ta[ta]\nended\n{prompt}")

    # Ctrl+C stops a program that waits, whichever source it came from.
    ask()
    send("par")
    expect("partial answer", "par", "par")
    started = time.monotonic()
    send("\x03")
    expect("interrupt from serial", f"^C\n{prompt}")
    print(f"EFI session: prompt {1000 * (time.monotonic() - started):.0f} ms after Ctrl+C", flush=True)
    ask()
    press("ctrl-c")
    expect("interrupt from the keyboard", f"^C\n{prompt}")

    # It stops one that computes. What was typed before it never runs, what comes after does.
    send("spinner\r")
    expect("spinner", "spinner\n", "spinner\r\n")
    send("help\r\x03version\r")
    expect("interrupt of a computation", f"^C\n{prompt}")
    expect("command after an interrupt", version)

    send("spinner\r")
    expect("spinner for the keyboard", "spinner\n", "spinner\r\n")
    press("ctrl-c")
    expect("interrupt of a computation from the keyboard", f"^C\n{prompt}")

    # And one that writes without end, from which what it wrote is still shown.
    for source, interrupt in (("serial", lambda: send("\x03")), ("the keyboard", lambda: press("ctrl-c"))):
        send("flooder\r")
        through("flooding the console\r\n", "flooder")
        interrupt()
        reply = through(prompt, f"interrupt of a writer from {source}")
        check(reply.count("^C") == 1 and len(reply.partition("^C")[2]) <= 300, repr(reply[-600:]))
        send("version\r")
        expect(f"command after a writer stopped from {source}", version)

    # Nobody reads more than 4 KiB. The loss is said once, and nothing of it runs.
    send("spinner\r")
    expect("second spinner", "spinner\n", "spinner\r\n")
    send("help\r" * 1000 + "\x03version\r")
    expect("lost lines", f"Too much typed ahead. Lines were lost.\n^C\n{prompt}")
    expect("command after lost lines", version)

    # A program that does not read leaves a long paste to the commands after it.
    send("objects\r" + "version\r" * 40)
    expect("program before a paste", f"objects\nObjects: 2000 made, 16 kept, 2000 ended, 0 damaged\n{prompt}")
    for number in range(40):
        expect(f"pasted command {number + 1}", version)

    # The streams keep their own order. Which of two ready ones comes first is the session's choice.
    send("reader diagnose\r")
    reply = through(prompt, "both streams")
    ending = f"reader: exited with 2\n{prompt}"
    streams = ("half a lineusage: reader\n", "usage: reader\nhalf a line\n")
    check(reply in ["reader diagnose\n" + text + ending for text in streams], repr(reply))

    # At the prompt Ctrl+C clears a line, does nothing without one, and Ctrl+D never ends the session.
    # The echo shows that the interpreter has the characters. Those it has not are thrown away unseen.
    send("vers")
    expect("part of a command", "vers", "vers")
    send("\x03")
    expect("interrupted command", f"^C\n{prompt}")
    send("\x03\x04version\r")
    expect("control keys at an empty prompt", version)

    # Inside a command Ctrl+D spoils it. Left out, it would make one command of two halves.
    send("ver\x04sion\rversion\r")
    expect("end of input inside a command", f"ver\nInvalid character in command.\n{prompt}")
    expect("command after a spoiled one", version)
    send("shutdown\r")
    expect("interactive stop", "shutdown\nPowering off\n" + stopped, "session stopped\r\n")


def pipelines(send, expect, through, press):
    """Programs joined by bars: what passes between them, what the user types for the first, and the refusals."""
    version = f"version\n{product['banner']}\n{prompt}"

    def run(line, reply, step):
        send(line + "\r")
        expect(step, f"{line}\n{reply}{prompt}")

    # Every stage runs at once. The output of each is the input of the next, the question of greet too.
    run("version | count", "1\n", "two stages")
    run("greet Ada | greet", "What is your name?\nHello, Hello, Ada!!\n", "an answer from a pipe")
    run("version|greet|count", "2\n", "three stages without spaces")
    run("version | greet | greet | count", "2\n", "four stages")
    run('greet "a|b"', "Hello, a|b!\n", "a bar in quotes")
    press(*"version", "spc", "shift-backslash", "spc", *"count", "ret")
    expect("pipeline from the keyboard", f"version | count\n1\n{prompt}")

    # A request is refused as a whole, and a refusal of one of its commands names that command.
    run("version | nosuch", "nosuch: Unknown command. Type help for commands.\n", "unknown second stage")
    run("version | version", "version: Takes no input from a bar.\n", "a stage that reads nothing")
    run("help | count", "help cannot be joined with a bar.\n", "a built-in with a bar")
    run("version |", "Missing command next to a bar.\n", "missing stage")
    run("version" + " | count" * 4, "Too many commands.\n", "five stages")
    run("greet a|b", "b: Unknown command. Type help for commands.\n", "a bar without quotes")

    # What is typed goes to the first stage alone, Ctrl+D included.
    send("greet | count\r")
    expect("pipeline that asks", "greet | count\n", "count\r\n")
    send("Artem\r")
    expect("answer to a pipeline", f"Artem\n2\n{prompt}")
    send("count | count\r")
    expect("two counts", "count | count\n", "count\r\n")
    send("a\rb\r\x04")
    expect("end of the first stage's input", f"a\nb\n1\n{prompt}")
    send("count | count\r")
    expect("two counts for the keyboard", "count | count\n", "count\r\n")
    press("a", "ctrl-d")
    expect("end of the first stage's input from the keyboard", f"a1\n{prompt}")

    # Ctrl+C stops every stage, whichever end waits.
    send("greet | count\r")
    expect("pipeline that waits for a name", "greet | count\n", "count\r\n")
    send("\x03")
    expect("interrupt of waiting stages", f"^C\n{prompt}")
    send("flooder | count\r")
    expect("pipeline that writes without end", "flooder | count\n", "count\r\n")
    send("\x03")
    expect("interrupt of a writer and its reader", f"^C\n{prompt}")
    send("greet | count\r")
    expect("pipeline for the keyboard", "greet | count\n", "count\r\n")
    press("ctrl-c")
    expect("interrupt of a pipeline from the keyboard", f"^C\n{prompt}")

    # A producer whose reader stopped early ends unnoticed. The same status chosen by a program is told.
    run("reader lines | greet", "What is your name?\nHello, one more line!\n", "reader that stops early")
    run("reader broken | count", "0\nreader: exited with 141\n", "a status of its own")
    run("reader broken | count x", "usage: count\nreader: exited with 141\ncount: exited with 2\n", "both failed")

    # A failure of either stage is told, with the other stage's output beside it.
    run("version | greet a b", "usage: greet [name]\ngreet: exited with 2\n", "status of the last stage")
    send("greet a b | count\r")
    reply = through(prompt, "status of the first stage")
    streams = ("usage: greet [name]\n0\n", "0\nusage: greet [name]\n")
    check(reply in [f"greet a b | count\n{text}greet: exited with 2\n{prompt}" for text in streams], repr(reply))

    # A paste holds a pipeline and the commands after it.
    send("version | count\rversion\r")
    expect("pasted pipeline", f"version | count\n1\n{prompt}")
    expect("command after a pasted pipeline", version)


def recover(port, through):
    """Nothing typed for a program or a shell that failed runs as a command, whatever is typed next does."""
    version = f"version\n{product['banner']}\n{prompt}"
    fresh = f"greet fresh\nHello, fresh!\n{prompt}"

    # Far more than the session reads ahead for the interpreter: most of it still waits in the port.
    stale = "version\r" * 100

    # The test peer faults at this byte. ShellChecks exercises a queued shutdown after sender loss.
    failure = "\x04\r"

    def send(text):
        port.sendall(text.encode())

    def expect(step, reply):
        result = through(prompt, step)
        check(result == reply, f"{step}: {result!r}, not {reply!r}")

    # A name that fills its column still stands apart from what it does.
    send("help\r")
    expect("help with a long name",
           f"help\n{product['help_text']([*product['shipped'], ('exhaustion', 'Fill the memory')])}{prompt}")

    for rest in ("version\r", stale, stale + "shut"):
        send("exhaustion\r" + rest)
        reply = through(prompt, "failed program")
        status = r"exhaustion\nfilling\nexhaustion: stopped by a fault: [^\n]+\n"
        check(re.fullmatch(status + re.escape(prompt), reply), f"failed program: {reply!r}")
        send("greet fresh\r")
        expect("command after a failed program", fresh)

    # A stage that faults is told, after what the stage behind it made of its output.
    send("exhaustion | count\r")
    reply = through(prompt, "failed stage")
    status = r"exhaustion \| count\n1\nexhaustion: stopped by a fault: [^\n]+\n"
    check(re.fullmatch(status + re.escape(prompt), reply), f"failed stage: {reply!r}")

    # The same after a bar. What was pasted behind it was meant for the failed launch and never runs.
    send("version | exhaustion\rversion\r")
    reply = through(prompt, "failed second stage")
    status = r"version \| exhaustion\nfilling\nexhaustion: stopped by a fault: [^\n]+\n"
    check(re.fullmatch(status + re.escape(prompt), reply), f"failed second stage: {reply!r}")
    send("greet fresh\r")
    expect("command after a failed second stage", fresh)

    # A program that ends on its own, even with a failure, leaves what follows to the commands.
    send("greet a b\rversion\r")
    expect("program with a failure status", f"greet a b\nusage: greet [name]\ngreet: exited with 2\n{prompt}")
    expect("command after a failure status", version)

    for rest in ("version\r", stale, stale + "shut"):
        send(failure + rest)
        expect("failed shell", "\n" + prompt)
        send("greet fresh\r")
        expect("command after a failed shell", fresh)

    send("shutdown\r")
    reply = through("session stopped\r\n", "recovery stop")
    check(reply == "shutdown\nPowering off\n" + stopped, repr(reply))


def check_probe(case, reply):
    version = f"version\n{product['banner']}\n{prompt}"
    denied = "\nPermission denied.\n" + prompt
    # A command this session may not launch is listed all the same.
    help_reply = "help\n" + product["help_text"]([("version", "Show system version")]) + prompt
    if case == "failed child":
        status = r"filling\nexhaustion: stopped by a fault: [^\n]+\n"
        check(re.fullmatch(status + re.escape(prompt + version + stopped), reply), repr(reply))
        return
    if case == "filled":
        # Output and diagnostics are whole the first time. The program stopped with both full adds at most what
        # fits into the room that showing them makes.
        whole = "o" * 255 + "\n" + "e" * 1023 + "\n" + prompt + "^C" + "o" * 255 + "\n"
        check(re.fullmatch(re.escape(whole) + "e{256,512}\n" + re.escape(prompt + version + stopped), reply), repr(reply))
        return
    expected = {
        "unlisted": prompt + version,
        "malformed": prompt + version,
        "no launch": "version" + denied + help_reply,
        "no summary": "about" + denied + version,
        "no power": "shutdown" + denied + version,
        # Two requests in one batch start one program, however late the session reads the second.
        "busy": product["banner"] + "\n" + prompt + version,
        "pair": product["banner"] + "\n" + prompt + version,
        "partial": "shut\n" + prompt + "down\nUnknown command. Type help for commands.\n" + prompt + version,
        "blocked": ("flooding the console\n" * 13)[:256] + "\n\n" + prompt + version,
        # The question went to the second program, which never got to count it.
        "asked": "\n" + prompt + version,
        "limit": ("\n" + prompt) * 3 + prefix + "shell recovery failed: restart limit\n",
        "stop recovery": "",
        "exit": prefix + "shell session failed: interpreter exited\n",
    }
    check(reply == expected[case] + stopped, f"{case}: {reply!r}")


def boot(loader, kernel, ram, drive):
    """Run the session image on a machine with `ram` MiB, with `drive` at its serial port and monitor."""
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        disk = root / "boot.img"
        subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, disk], check=True)
        cmd = product["fixture"]["machine"](root, disk, ram, serial="unix:serial,server=on,wait=on",
                                           monitor="unix:monitor,server=on,wait=off", keyboard=True, resolution=(640, 480))
        with subprocess.Popen(cmd, cwd=root) as vm:
            try:
                with product["connect"](vm, root / "serial") as port, \
                        product["connect"](vm, root / "monitor") as monitor:
                    drive(port, monitor, root)
                    check(vm.wait(timeout=8) == 0, "power-off failed")
            finally:
                if vm.poll() is None:
                    vm.kill()
                    vm.wait()


def main():
    loader, kernel = sys.argv[1:]
    boot(loader, kernel, ordinary, exercise)
    print(f"EFI session: every thread stack held, {roomy} MiB", flush=True)
    boot(loader, kernel, roomy, run_out_of_stacks)
    print("EFI session PASS")


if __name__ == "__main__":
    main()
