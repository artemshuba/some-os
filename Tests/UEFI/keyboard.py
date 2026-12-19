"""Exercise the actual virtio-input event queue, including device selection and refill."""
from pathlib import Path
import runpy
import socket
import subprocess
import sys
import tempfile
import time

product = runpy.run_path("Tests/UEFI/product.py")
fixture = product["fixture"]
check = product["check"]
prompt = product["prompt"]
banner = product["banner"]


def monitor(vm, command):
    vm.stdin.write((command + "\n").encode())
    vm.stdin.flush()


def type_keys(vm, keys):
    for key in keys:
        monitor(vm, f"sendkey {key} 20")
        time.sleep(0.06)


def shared_line(vm, port):
    """Edit a serial command with the keyboard, then verify the next prompt still accepts serial."""
    def read_through(marker):
        data = bytearray()
        deadline = time.monotonic() + 45
        while not data.endswith(marker.encode()):
            check(time.monotonic() < deadline, f"waiting for {marker!r}: {data[-1200:]!r}")
            try:
                chunk = port.recv(8192)
            except socket.timeout:
                continue
            check(chunk and b"PANIC:" not in chunk, f"serial stopped: {data[-1200:]!r} {chunk!r}")
            data.extend(chunk)
        return data.decode(errors="replace").replace("\r\n", "\n")

    check("keyboard online\n" in read_through(prompt), "missing keyboard")
    port.sendall(b"versiox")
    check(read_through("versiox") == "versiox", "serial echo")
    type_keys(vm, ["backspace", "n", "ret"])
    check(read_through(prompt) == f"\b \bn\n{banner}\n{prompt}", "keyboard edit")
    port.sendall(b"shutdown\r")
    check(read_through("Powering off\r\n") == "shutdown\nPowering off\n", "serial shutdown")


def exercise(root, disk, keyboard, tablet, mixed=False):
    # For keyboard-only input the serial endpoint is a file. No test byte can enter through PL011.
    serial = "file:serial" if keyboard and not mixed else "unix:serial,server=on,wait=on"
    # The tablet-only boot also exercises serial with neither optional branch present.
    cmd = fixture["machine"](root, disk, 128, serial=serial, monitor="stdio", keyboard=keyboard and not mixed,
                             resolution=(1280, 720) if keyboard else None)
    if tablet:
        cmd.extend(["-device", "virtio-tablet-device"])
    if mixed:
        # Exercise both possible probe orders for two devices with the same VirtIO ID.
        cmd.extend(["-device", "virtio-keyboard-device"])
    with (root / "monitor").open("wb") as output, subprocess.Popen(
        cmd, cwd=root, stdin=subprocess.PIPE, stdout=output, stderr=subprocess.STDOUT
    ) as vm:
        def until(marker, timeout=6):
            deadline = time.monotonic() + timeout
            while True:
                file = root / "serial"
                log = file.read_bytes().decode(errors="replace").replace("\r\n", "\n") if file.exists() else ""
                check("PANIC:" not in log, log[-1200:])
                if marker in log:
                    return log
                check(vm.poll() is None and time.monotonic() < deadline, f"waiting for {marker!r}: {log[-1200:]!r}")
                time.sleep(0.02)

        try:
            if mixed:
                with product["connect"](vm, root / "serial") as port:
                    shared_line(vm, port)
            elif keyboard:
                boot = until(prompt, 45)
                check("keyboard online\n" in boot, boot[-1200:])
                type_keys(vm, ["shift-a", "backspace", "ctrl-c", *"version", "ret"])
                until(f"{prompt}A\b \bversion\n{banner}\n{prompt}")
                # A second launch from the keyboard, right after the first, makes its heap anew.
                type_keys(vm, [*"version", "ret"])
                until(f"{prompt}A\b \bversion\n{banner}\n{prompt}version\n{banner}\n{prompt}")
                type_keys(vm, [*"help", "ret"])
                until(f"{prompt}help\nhelp      List commands\nabout     Show system information\nversion   Show system version\nshutdown  Power off\n{prompt}")
                type_keys(vm, [*"shutdown", "ret"])
                until(f"{prompt}shutdown\nPowering off\n")
            else:
                with product["connect"](vm, root / "serial") as port:
                    boot = product["interact"](port, False, False)
                    check("keyboard online" not in boot and "keyboard timeout" not in boot, boot[-1200:])
                    check("Display: Serial only\n" in boot and "Graphics: Unavailable\n" in boot, boot[-1200:])
                    check("display online" not in boot and ", serial only" not in boot, boot[-1200:])
            check(vm.wait(timeout=6) == 0, "QEMU failed")
        except Exception:
            if vm.poll() is None:
                monitor(vm, "stop")
                monitor(vm, "info registers")
                monitor(vm, "info virtio")
                monitor(vm, "quit")
                vm.wait(timeout=5)
            print((root / "monitor").read_text(errors="replace")[-2600:], file=sys.stderr)
            raise
        finally:
            if vm.poll() is None:
                vm.kill()
                vm.wait()


def main():
    loader, kernel = sys.argv[1:]
    configurations = [(True, False, False), (True, True, False), (False, True, False), (True, True, True)]
    for keyboard, tablet, mixed in configurations:
        print(f"EFI input: keyboard={keyboard}, tablet={tablet}, mixed={mixed}", flush=True)
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            disk = root / "boot.img"
            subprocess.run([sys.executable, "-I", "Tools/uefi-image.py", loader, kernel, disk], check=True)
            exercise(root, disk, keyboard, tablet, mixed)
    print("EFI keyboard PASS")


if __name__ == "__main__":
    main()
