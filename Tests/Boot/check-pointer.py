"""Drive actual virtio-input devices through QMP. The guest observes only evdev reports."""

import json
import os
from pathlib import Path
import re
import runpy
import socket
import subprocess
import sys
import time


def key(name, down):
    return {"type": "key", "data": {"down": down, "key": {"type": "qcode", "data": name}}}


def button(name, down):
    return {"type": "btn", "data": {"down": down, "button": name}}


def motion(kind, x, y):
    return [{"type": kind, "data": {"axis": axis, "value": value}} for axis, value in (("x", x), ("y", y))]


def drive(log, monitor, mode, timeout):
    deadline = time.monotonic() + int(timeout)

    def wait(marker, count=1):
        while time.monotonic() < deadline:
            if log.exists() and log.read_text().count(marker) >= count:
                return
            time.sleep(0.02)
        raise SystemExit(f"POINTER: missing {marker} occurrence {count} in {mode}")

    wait("input ready 0")
    with socket.socket(socket.AF_UNIX) as connection:
        connection.settimeout(3)
        connection.connect(monitor)
        stream = connection.makefile("rb")
        assert "QMP" in json.loads(stream.readline())

        def execute(command, **arguments):
            connection.sendall(json.dumps({"execute": command, "arguments": arguments}).encode() + b"\n")
            while True:
                result = json.loads(stream.readline())
                if "event" not in result:
                    if "error" in result:
                        raise SystemExit(f"POINTER: {result}")
                    return

        def send(*events):
            execute("input-send-event", events=events)

        def escape():
            send(key("esc", True), key("esc", False))

        execute("qmp_capabilities")
        if mode == "tablet":
            # Cursor-only frames may race the display replacement before the second client is ready.
            wait("input ready 2")
            send(*motion("abs", 1282, 1368))
        wait("interactive 0")
        wait("interactive 1")
        if mode == "mouse":
            wait("input ready 1")
            shot = log.parent / "cursor.ppm"
            execute("screendump", filename=str(shot))
            header = runpy.run_path(str(Path(__file__).with_name("check-display.py")))["ppm_header"]
            frame = header(shot.read_bytes())
            start = 3 * (246 * 640 + 320)
            if not frame or frame[:2] != (640, 480) or frame[2][start:start + 6] != bytes([8] * 3 + [255] * 3):
                raise SystemExit("POINTER: missing cursor above the front image")
            send(button("left", True))
            wait("pointer 1 320 240 buttons 1")
            send(button("left", False))
            wait("domain layers: sample ")
            send(button("left", True))
            wait("pointer 1 320 240 buttons 1", 2)
            # Hold through several frame intervals before starting the drag.
            time.sleep(0.25)
            send(*motion("rel", 500, 500))
            wait("pointer 1 639 479 buttons 1")
            send(button("left", False))
            wait("pointer 1 639 479 buttons 0")
            send(*motion("rel", -539, -379))
            wait("pointer 0 100 100 buttons 0")
            send(key("shift", True))
            wait("key 1 42 1 mods 1")
            send(button("wheel-up", True), button("wheel-up", False))
            wait("pointer 0 100 100 buttons 0 wheel 1 mods 1")
            send(key("a", True), key("a", False), key("shift", False))
            wait("text 1 65")
            wait("key 1 42 0 mods 0")
            send(key("a", True))
            wait("text 1 97")
            send(button("right", True))
            wait("pointer 0 100 100 buttons 2")
            send(button("right", False))
            send(key("a", False), key("c", True), key("c", False))
            wait("text 0 99")
            send(*motion("rel", 539, 379), button("right", True))
            wait("pointer 1 639 479 buttons 2")
            send(button("right", False))
        elif mode == "tablet":
            send(*motion("abs", 16384, 16384), button("left", True))
            wait("pointer 1 320 240 buttons 1")
            wait("cancel 1 source 2")
            wait("input ready 2", 2)
            send(button("left", False))
            send(*motion("abs", 0, 0))
            send(*motion("abs", 16384, 16384), button("left", True))
            wait("pointer 1 320 240 buttons 1", 2)
            send(*motion("abs", 32767, 32767))
            wait("pointer 1 639 479 buttons 1")
            send(*motion("abs", 0, 0))
            wait("pointer 1 0 0 buttons 1")
        else:
            send(key("a", True), key("a", False))
            wait("text 1 97")

        escape()
        wait("departed 1")
        if mode == "tablet":
            send(*motion("abs", 5128, 6841))
            send(button("left", False))
            send(button("right", True))
            wait("pointer 0 100 100 buttons 2")
            send(button("right", False))
            wait("pointer 0 100 100 buttons 0")
        send(key("b", True), key("b", False))
        wait("text 0 98")
        escape()


def boot(kernel, timeout, exceptions, mode, devices):
    directory = Path(kernel).parent / ("pointer-" + mode)
    directory.mkdir(exist_ok=True)
    monitor = os.path.relpath(directory / "q.sock")
    log = directory / "serial-raw.log"
    log.unlink(missing_ok=True)
    Path(monitor).unlink(missing_ok=True)
    flags = os.environ["QEMU_MACHINE_FLAGS"] + f" -qmp unix:{monitor},server=on,wait=off"
    for device in devices:
        flags += f" -device virtio-{device}-device"
    restart = mode == "tablet"
    profile = "graphics=pointer-restart" if restart else "graphics=pointer"
    process = subprocess.Popen(["sh", "Tests/Boot/boot-test.sh", "--expect", "pass", "--timeout", timeout,
                                "--qemu-arg", "-append", "--qemu-arg", profile, kernel, directory],
                               env=dict(os.environ, QEMU_MACHINE_FLAGS=flags))
    try:
        drive(log, monitor, mode, timeout)
    finally:
        status = process.wait(timeout=int(timeout) + 10)
    if status or "graphics: port quiet, quotas, slots and pages returned" not in log.read_text():
        raise SystemExit(f"POINTER: incomplete shutdown in {mode}")
    if mode == "mouse":
        serial = log.read_text()
        held = re.findall(r"held 1 at (\d+ \d+)", serial)
        if "key 0 30 0" in serial or len(held) < 3 or held[1] != held[2]:
            raise SystemExit(f"POINTER: foreign key release={'key 0 30 0' in serial}, "
                             f"translations on press and first drag={held[1:3]}")
    if any(token in log.read_text() for token in ("text 0 65", "text 0 97", "pointer 0 100 100 buttons 1")):
        raise SystemExit("POINTER: delivery to the wrong client")
    subprocess.run(["sh", "Tests/Boot/check-exception-log.sh", "--expect", "power-off",
                    "--domain-faults", "2" if restart else "1", *exceptions, directory / "qemu.log"], check=True)
    print("POINTER: verified", mode)


if __name__ == "__main__":
    for name, ports in (("mouse", ("mouse", "keyboard")), ("tablet", ("keyboard", "tablet")),
                        ("keyboard", ("keyboard",))):
        boot(sys.argv[1], sys.argv[2], sys.argv[3:], name, ports)
