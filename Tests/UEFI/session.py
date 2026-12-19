"""Check rollback and resource return through the real firmware serial port."""
from pathlib import Path
import re
import runpy
import socket
import subprocess
import sys
import tempfile
import time

product = runpy.run_path("Tests/UEFI/product.py")
check = product["check"]
prompt = product["prompt"]
prefix = product["name"] + ": "
stopped = prefix + "session stopped\n"
fallback = prefix + "terminal unavailable, serial only\n"


def exercise(port):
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

    probes = ("unlisted", "malformed", "no launch", "no summary", "no power", "failed child", "partial",
              "blocked", "limit", "stop recovery", "exit")
    for index, case in enumerate(("normal", "refused", "silent", "pressure", "stalled", *probes, "early fault", "normal", "unready")):
        print(f"EFI session {index + 1} {case}", flush=True)
        if case in ("unready", "early fault"):
            log = through("session stopped\r\n", case)
            cause = "ready timeout" if case == "unready" else "ended before ready"
            diagnostic = prefix + f"shell startup failed: {cause}\n"
            check(log == prefix + "display online 640x480\n" + diagnostic + stopped, "shell readiness: " + log)
            continue
        log = through(prompt, case, 45 if index == 0 else 8)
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
        check(log.count(", serial only\n") == int(case in ("refused", "silent", "pressure")), log)
        if case == "pressure":
            check(fallback in log, "full terminal stream did not fall back")
        port.sendall(b"version\r")
        reply = through(prompt, case + " version")
        check(reply == f"version\n{product['banner']}\n{prompt}", repr(reply))
        if case == "stalled":
            check(through("serial only\r\n", "stalled surface") == fallback, "missing stall diagnostic")
        if index == 0:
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
    end = through("live growth ", "port release") + through("\r\n", "heap accounting")
    check(end.startswith(prefix + "session released, reusable stack pages "), end)
    print(end, end="", flush=True)


def check_probe(case, reply):
    version = f"version\n{product['banner']}\n{prompt}"
    denied = "\nPermission denied.\n" + prompt
    help_reply = ("help\nhelp      List commands\nabout     Show system information\n"
                  "version   Show system version\nshutdown  Power off\n" + prompt)
    if case == "failed child":
        status = r"filling\nexhaustion: stopped by a fault: [^\n]+\n"
        check(re.fullmatch(status + re.escape(prompt + version + stopped), reply), repr(reply))
        return
    expected = {
        "unlisted": prompt + version,
        "malformed": prompt + version,
        "no launch": "version" + denied + help_reply,
        "no summary": "about" + denied + version,
        "no power": "shutdown" + denied + version,
        "partial": "shut\n" + prompt + "down\nUnknown command. Type help for commands.\n" + prompt + version,
        "blocked": ("flooding the console\n" * 13)[:256] + "\n\n" + prompt + version,
        "limit": ("\n" + prompt) * 3 + prefix + "shell recovery failed: restart limit\n",
        "stop recovery": "",
        "exit": prefix + "shell session failed: interpreter exited\n",
    }
    check(reply == expected[case] + stopped, f"{case}: {reply!r}")


def main():
    loader, kernel = sys.argv[1:]
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        disk = root / "boot.img"
        subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, disk], check=True)
        cmd = product["fixture"]["machine"](root, disk, 128, serial="unix:serial,server=on,wait=on",
                                           monitor="none", keyboard=True, resolution=(640, 480))
        with subprocess.Popen(cmd, cwd=root) as vm:
            try:
                with product["connect"](vm, root / "serial") as port:
                    exercise(port)
                    check(vm.wait(timeout=8) == 0, "power-off failed")
            finally:
                if vm.poll() is None:
                    vm.kill()
                    vm.wait()
    print("EFI session PASS")


if __name__ == "__main__":
    main()
