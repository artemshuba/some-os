"""What every peer of the TCP scenario knows of the guest: its serial console, and how it has to end."""
import os
import selectors
import time

VERDICT = b"tcp: faulted, restarted, stopped, all pages, slots, stacks and waits returned\r\n"

# What QEMU says when another program took the port between its reservation and the boot.
PORT_TAKEN = (b"Address already in use", b"Could not set up host forwarding rule")


def check(condition, message):
    if not condition:
        raise RuntimeError(f"tcp: {message}")


class Scenario:
    """The machine that runs the scenario. Other sources of events can join `events`, each with what to
    call when it is ready."""

    def __init__(self, process, folder):
        self.process = process
        self.log = folder / "serial.log"
        self.serial = bytearray()
        self.events = selectors.DefaultSelector()
        self.events.register(process.stdout, selectors.EVENT_READ)

    def pump(self, timeout):
        """Take what has come within `timeout`. Returns whether the machine still runs."""
        for key, ready in self.events.select(max(timeout, 0)):
            if key.data is not None:
                key.data(ready)
                continue
            chunk = os.read(self.process.stdout.fileno(), 8192)
            if not chunk:
                return False
            self.serial.extend(chunk)
            self.log.write_bytes(self.serial)
            print(chunk.decode(errors="replace"), end="", flush=True)
        return True

    def run(self, timeout):
        """Take what has come within `timeout` from a machine that has no reason to end."""
        if not self.pump(timeout):
            if any(line in self.serial for line in PORT_TAKEN):
                raise FileExistsError("guest port in use")
            raise RuntimeError("tcp: the machine ended early")

    def mark(self, text, timeout=30):
        """Wait until the guest writes a line that is `text`."""
        deadline = time.monotonic() + timeout
        while text.encode() + b"\r\n" not in self.serial:
            check(time.monotonic() < deadline, f"no line '{text}'")
            self.run(deadline - time.monotonic())

    def finish(self):
        """Wait for the machine's end, which must be the good one."""
        deadline = time.monotonic() + 30
        while self.pump(deadline - time.monotonic()):
            check(time.monotonic() < deadline, "the machine does not end")
        status = self.process.wait(timeout=5)
        check(status == 0 and VERDICT in self.serial and b": BOOT PASS" in self.serial, f"bad verdict, exit {status}")
