"""One loopback datagram per Ethernet frame. Serial carries only phase markers."""
from pathlib import Path
import os
import secrets
import selectors
import signal
import socket
import subprocess
import sys
import time

HOST = "127.0.0.1"
PEER = bytes.fromhex("025400123401")
TYPE = bytes.fromhex("88b5")
TIMEOUT = 50


def packet(mac, number, reply=False):
    """The guest must swap addresses and transform the entire variable-length payload."""
    size = 1514 if number % 2 else 60
    if 1 <= number <= 32:
        size = 1514 if number <= 16 else 60
    body = number.to_bytes(2, "big") + bytes((17 * i + 31 * number + mac[-1]) % 256 for i in range(16, size))
    if reply:
        return PEER + mac + TYPE + bytes(b ^ 0x5a for b in body)
    return mac + PEER + TYPE + body


def exchange(process, wire, guest, mac, folder):
    deadline = time.monotonic() + TIMEOUT
    serial = bytearray()
    sent = set()
    expected = 0
    waiting = False

    def send(number):
        wire.sendto(packet(mac, number), guest)
        sent.add(number)

    def advance():
        if waiting and expected == 1 and 1 not in sent:
            send(1)
        if b"net: pause\r\n" in serial and expected == 257 and 401 not in sent:
            for number in range(401, 409):
                send(number)

    with selectors.DefaultSelector() as events:
        events.register(process.stdout, selectors.EVENT_READ)
        events.register(wire, selectors.EVENT_READ)
        while events.get_map():
            remaining = deadline - time.monotonic()
            ready = events.select(remaining) if remaining > 0 else []
            if not ready:
                raise RuntimeError(f"timeout awaiting frame {expected}, sent {len(sent)}")
            for key, _ in ready:
                if key.fileobj == wire:
                    data, sender = wire.recvfrom(65536)
                    if sender != guest:
                        raise RuntimeError("unexpected wire peer")
                    # Reset may cancel this TX before QEMU takes it.
                    if expected == 0 and data == packet(mac, 301, True):
                        continue
                    if expected > 259 or data != packet(mac, expected, True):
                        raise RuntimeError(f"bad frame {expected}: {len(data)} bytes, prefix {data[:20].hex()}")
                    expected += 1
                    if 2 <= expected <= 256 or expected == 259:
                        send(expected)
                else:
                    chunk = os.read(process.stdout.fileno(), 8192)
                    if not chunk:
                        events.unregister(process.stdout)
                        if expected != 260:
                            wire.setblocking(False)
                            try:
                                data, sender = wire.recvfrom(65536)
                            except BlockingIOError:
                                data, sender = None, None
                            if expected == 259 and sender == guest and data == packet(mac, 259, True):
                                expected += 1
                        events.unregister(wire)
                        break
                    serial.extend(chunk)
                    (folder / "serial.log").write_bytes(serial)
                    print(chunk.decode(errors="replace"), end="", flush=True)
                    if b"net: fault-ready\r\n" in serial and 301 not in sent:
                        send(301)
                    waiting = b"net: waiting\r\n" in serial
                advance()

    status = process.wait(timeout=max(0.1, deadline - time.monotonic()))
    if b"Address already in use" in serial:
        raise FileExistsError("guest port in use")
    required = (b"net: features 0x0000000100000020 queues 64 64", b"net: RX 265 delivered 261 dropped 4 TX 260", b"net: stopped, faulted, restarted, "
                b"all pages, slots, stacks and lines returned", b": BOOT PASS")
    if status or expected != 260 or len(sent) != 266 or not all(line in serial for line in required):
        raise RuntimeError(f"network verdict failed: exit={status} sent={len(sent)} verified={expected}")
    print(f"NET: host verified {expected} frames from {mac.hex(':')}, sent {len(sent)}")


def run(qemu, kernel, point, flags, order):
    folder = Path(kernel).parent / f"wire-{order}"
    folder.mkdir(parents=True, exist_ok=True)
    mac = bytes.fromhex("52540012") + bytes([order]) + secrets.token_bytes(1)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as wire:
        wire.bind((HOST, 0))
        for attempt in range(3):
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as reservation:
                reservation.bind((HOST, 0))
                guest = reservation.getsockname()
            backend = (f"dgram,id=wire,local.type=inet,local.host={HOST},local.port={guest[1]},"
                       f"remote.type=inet,remote.host={HOST},remote.port={wire.getsockname()[1]}")
            hardware = flags.copy()
            pos = hardware.index("-device") if order else len(hardware)
            hardware[pos:pos] = ["-device", f"virtio-net-device,netdev=wire,mac={mac.hex(':')}"]
            log = folder / "qemu.log"
            command = [qemu, "-netdev", backend, *hardware, "-serial", "stdio", "-kernel", kernel,
                       "-d", "int,guest_errors", "-D", str(log)]
            process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                       stderr=subprocess.STDOUT)
            try:
                exchange(process, wire, guest, mac, folder)
            except FileExistsError:
                if attempt == 2:
                    raise
                wire.setblocking(True)
                continue
            finally:
                if process.poll() is None:
                    process.kill()
                process.wait()
                process.stdout.close()
            subprocess.run(["sh", "Tests/Boot/check-exception-log.sh", "--cores", flags[flags.index("-smp") + 1],
                            "--expect", "power-off", "--interrupts", "3", "--domain-faults", "1",
                            "--preemption-point", point, str(log)], check=True)
            return


def terminate(signum, _frame):
    raise SystemExit(128 + signum)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, terminate)
    qemu, kernel, option, point, *flags = sys.argv[1:]
    if option != "--preemption-point" or not point:
        raise SystemExit("missing preemption point")
    subprocess.run([qemu, "--version"], check=True, timeout=5)
    for order in range(2):
        run(qemu, kernel, point, flags, order)
