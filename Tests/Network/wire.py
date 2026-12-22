"""One loopback datagram per Ethernet frame. Serial carries only phase markers."""
from pathlib import Path
import os
import runpy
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

# How many ports are tried, since another program may take one before QEMU does.
ATTEMPTS = 3


def packet(mac, number, reply=False):
    """The guest must swap addresses and transform the entire variable-length payload."""
    size = 1514 if number % 2 else 60
    if 1 <= number <= 32:
        size = 1514 if number <= 16 else 60
    body = number.to_bytes(2, "big") + bytes((17 * i + 31 * number + mac[-1]) % 256 for i in range(16, size))
    if reply:
        return PEER + mac + TYPE + bytes(b ^ 0x5a for b in body)
    return mac + PEER + TYPE + body


def exchange(process, wire, guest, mac, folder, ipv4=None):
    deadline = time.monotonic() + TIMEOUT
    serial = bytearray()
    sent = set()
    expected = 0
    waiting = False
    saw_fault_tx = False

    def send(number):
        wire.sendto(packet(mac, number), guest)
        sent.add(number)

    def accept(data, sender):
        nonlocal expected, saw_fault_tx
        if sender != guest:
            raise RuntimeError("unexpected wire peer")
        # Reset may cancel the one published TX before QEMU takes it.
        if expected == 0 and not saw_fault_tx and 301 in sent and data == packet(mac, 301, True):
            saw_fault_tx = True
            return
        if expected == 261 and ipv4 is not None:
            ipv4.accept(data)
            return
        if expected > 260 or data != packet(mac, expected, True):
            raise RuntimeError(f"bad frame {expected}: {len(data)} bytes, prefix {data[:20].hex()}")
        expected += 1
        if 2 <= expected <= 256 or expected == 259:
            send(expected)

    def advance():
        if expected == 261 and ipv4 is not None:
            ipv4.advance(serial)
        if waiting and expected == 1 and 1 not in sent:
            send(1)
        if b"net: pause\r\n" in serial and expected == 257 and 401 not in sent:
            for number in range(401, 409):
                send(number)
        if b"net: receiver closed\r\n" in serial and expected == 260 and 501 not in sent:
            for number in range(501, 509):
                send(number)
        if b"net: one more\r\n" in serial and 509 not in sent:
            send(509)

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
                    accept(*wire.recvfrom(65536))
                else:
                    chunk = os.read(process.stdout.fileno(), 8192)
                    if not chunk:
                        events.unregister(process.stdout)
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
    # Serial EOF and the last datagram can become readable in either order.
    # After QEMU exits, validate everything left on the socket, including any duplicate.
    wire.setblocking(False)
    while True:
        try:
            frame = wire.recvfrom(65536)
        except BlockingIOError:
            break
        accept(*frame)
        advance()

    if ipv4 is not None:
        ipv4.finish(serial)

    required = (b"net: features 0x0000000100000020 queues 64 64", b"net: RX 274 delivered 261 dropped 13 TX 261", b"net: stopped, faulted, restarted, "
                b"all pages, slots, stacks and lines returned", b": BOOT PASS")
    if status or expected != 261 or len(sent) != 275 or not all(line in serial for line in required):
        raise RuntimeError(f"network verdict failed: exit={status} sent={len(sent)} verified={expected}")
    print(f"NET: host verified {expected} frames from {mac.hex(':')}, sent {len(sent)}")


def converse(process, wire, guest, mac, folder):
    """Check the link itself, and then the IPv4 service on it."""
    peer = runpy.run_path(str(Path(__file__).with_name("ipv4.py")))["IPv4Peer"]
    exchange(process, wire, guest, mac, folder, peer(PEER, mac, lambda data: wire.sendto(data, guest)))


def run(qemu, kernel, point, flags, order, talk=converse, domain_faults=1):
    """Boot the kernel with its interface on a loopback socket, and have `talk` hold the conversation."""
    folder, mac = prepare(kernel, f"wire-{order}", order)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as wire:
        wire.bind((HOST, 0))
        for attempt in range(ATTEMPTS):
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as reservation:
                reservation.bind((HOST, 0))
                guest = reservation.getsockname()
            backend = (f"dgram,id=wire,local.type=inet,local.host={HOST},local.port={guest[1]},"
                       f"remote.type=inet,remote.host={HOST},remote.port={wire.getsockname()[1]}")
            try:
                boot(qemu, kernel, point, flags, order, backend, mac, folder,
                     lambda process: talk(process, wire, guest, mac, folder), domain_faults)
            except FileExistsError:
                if attempt == ATTEMPTS - 1:
                    raise
                wire.setblocking(True)
                continue
            return


def prepare(kernel, name, order):
    """A folder for the logs of one boot, and an address for its interface."""
    folder = Path(kernel).parent / name
    folder.mkdir(parents=True, exist_ok=True)
    return folder, bytes.fromhex("52540012") + bytes([order]) + secrets.token_bytes(1)


def boot(qemu, kernel, point, flags, order, backend, mac, folder, talk, domain_faults=1):
    """Boot the kernel with its interface on `backend`, which is called "wire", for as long as `talk`
    takes. Then check the log of its exceptions, where `domain_faults` typed domains failed a check."""
    hardware = flags.copy()
    pos = hardware.index("-device") if order else len(hardware)
    hardware[pos:pos] = ["-device", f"virtio-net-device,netdev=wire,mac={mac.hex(':')}"]
    log = folder / "qemu.log"
    command = [qemu, "-netdev", backend, *hardware, "-serial", "stdio", "-kernel", kernel,
               "-d", "int,guest_errors", "-D", str(log)]
    process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT)
    try:
        talk(process)
    finally:
        if process.poll() is None:
            process.kill()
        process.wait()
        process.stdout.close()
    subprocess.run(["sh", "Tests/Boot/check-exception-log.sh", "--cores", flags[flags.index("-smp") + 1],
                    "--expect", "power-off", "--interrupts", "3", "--domain-faults", str(domain_faults),
                    "--preemption-point", point, str(log)], check=True)


def terminate(signum, _frame):
    raise SystemExit(128 + signum)


def main(orders, talk=converse, run=run, domain_faults=1):
    """Have `run` do one boot for each place of the interface among the devices, in which `domain_faults`
    typed domains fail a check."""
    signal.signal(signal.SIGTERM, terminate)
    qemu, kernel, option, point, *flags = sys.argv[1:]
    if option != "--preemption-point" or not point:
        raise SystemExit("missing preemption point")
    subprocess.run([qemu, "--version"], check=True, timeout=5)
    for order in orders:
        run(qemu, kernel, point, flags, order, talk, domain_faults)


if __name__ == "__main__":
    main(range(2))
