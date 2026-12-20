"""Scripted TCP peer for the two lives of the network service. It shares no code with the guest's TCP."""
from collections import deque, namedtuple
import os
from pathlib import Path
import runpy
import secrets
import selectors
from struct import pack, unpack
import time

here = Path(__file__)
wire = runpy.run_path(str(here.with_name("wire.py")))
ip = runpy.run_path(str(here.with_name("ipv4.py")))

FIN, SYN, RST, PSH, ACK = 1, 2, 4, 8, 16
ECHO, CLOSED_PORT = 7, 9
TCP = 6

# What the guest is started with: the limits of the service's connections.
SEGMENT, WINDOW, BUFFER = 1460, 5840, 6144
PLACES, HALF_OPEN = 8, 4

# The least the guest waits before it sends again, less what the host may see late of the first time.
FIRST_WAIT = 0.9
# Longer than any acknowledgment of the guest may wait, so that nothing more is on its way.
SETTLED = 0.4

# How often a closed window is asked before it opens.
PROBES = 3

Segment = namedtuple("Segment", "source port sequence acknowledgment flags window options data")


def offset(number, start):
    """The distance between two sequence numbers, negative when `number` is the earlier one."""
    return (number - start + 2**31) % 2**32 - 2**31


def check(condition, message):
    if not condition:
        raise RuntimeError(f"tcp: {message}")


class Line:
    """The wire and the serial console, read together."""

    def __init__(self, process, socket, guest, folder):
        self.process, self.socket, self.guest = process, socket, guest
        self.log = folder / "serial.log"
        self.serial = bytearray()
        self.frames = deque()
        self.events = selectors.DefaultSelector()
        self.events.register(process.stdout, selectors.EVENT_READ)
        self.events.register(socket, selectors.EVENT_READ)

    def pump(self, timeout):
        """Take what has come within `timeout`. Returns whether the machine still runs."""
        for key, _ in self.events.select(max(timeout, 0)):
            if key.fileobj == self.socket:
                data, sender = self.socket.recvfrom(65536)
                check(sender == self.guest, "unexpected wire peer")
                self.frames.append(data)
                continue
            chunk = os.read(self.process.stdout.fileno(), 8192)
            if not chunk:
                return False
            self.serial.extend(chunk)
            self.log.write_bytes(self.serial)
            print(chunk.decode(errors="replace"), end="", flush=True)
        return True

    def frame(self, timeout):
        """The next frame, or None when none comes in time."""
        deadline = time.monotonic() + timeout
        while not self.frames and time.monotonic() < deadline:
            self.alive(self.pump(deadline - time.monotonic()))
        return self.frames.popleft() if self.frames else None

    def mark(self, text, timeout=30):
        """Wait until the guest writes a line that is `text`."""
        deadline = time.monotonic() + timeout
        while text.encode() + b"\r\n" not in self.serial:
            check(time.monotonic() < deadline, f"no line '{text}'")
            self.alive(self.pump(deadline - time.monotonic()))

    def alive(self, running):
        if not running:
            if b"Address already in use" in self.serial:
                raise FileExistsError("guest port in use")
            raise RuntimeError("tcp: the machine ended early")

    def finish(self):
        """Wait for the machine's end. Nothing more may come."""
        deadline = time.monotonic() + 30
        while self.pump(deadline - time.monotonic()):
            check(time.monotonic() < deadline, "the machine does not end")
        status = self.process.wait(timeout=5)
        self.socket.setblocking(False)
        try:
            self.frames.append(self.socket.recvfrom(65536)[0])
        except BlockingIOError:
            pass
        check(not self.frames, "a frame after the end")
        return status


class Host:
    """The peer's end of the link: it answers for its address and checks every packet of the guest."""

    def __init__(self, line, mac):
        self.line = line
        self.node = ip["Node"](wire["PEER"], ip["HOST_IP"], 49152)
        self.guest = ip["Node"](mac, ip["GUEST_IP"], ECHO)
        self.question = ip["arp"](self.guest, self.node)
        self.segments = self.reminders = 0
        self.clients = {}

    def send(self, frame):
        self.line.socket.sendto(frame, self.line.guest)

    def answer(self):
        self.send(ip["arp"](self.node, self.guest, reply=True))

    def expect_question(self, timeout=2):
        """Wait for a request for this host's address, which must come before anything else."""
        check(self.line.frame(timeout) == self.question, "no question for the peer's address")

    def quiet(self, seconds, why):
        segment = self.segment(seconds)
        check(segment is None, f"{why}: {segment}")

    def is_reminder(self, segment):
        """Whether the guest only says again where a connection stands.

        It does so when a segment overtakes an older one on its way (RFC 9293, 3.10.7.4), and the frames
        of a burst can change places.
        """
        client = self.clients.get(segment.port)
        return (client is not None and segment.source == client.to and segment.flags == ACK and not segment.data
                and offset(segment.sequence, client.expected) <= 0
                and offset(segment.acknowledgment, client.next) <= 0)

    def segment(self, timeout, reminders=False):
        """The guest's next segment, or None when none comes in time. It skips reminders unless told not to."""
        deadline = time.monotonic() + timeout
        while (frame := self.line.frame(deadline - time.monotonic())) is not None:
            if frame == self.question:
                self.answer()
                continue
            self.segments += 1
            segment = self.parse(frame)
            if not reminders and self.is_reminder(segment):
                self.reminders += 1
                continue
            return segment
        return None

    def parse(self, frame):
        check(frame[12:14] == b"\x08\x00" and frame[23] == TCP, f"not a segment: {frame[:48].hex()}")
        check(len(frame) <= 1514, "a frame too long for the link")
        packet = frame[14:14 + unpack("!H", frame[16:18])[0]]
        # The library's packet, byte for byte, with zeros for padding and the same header for all.
        check(frame == ip["packet"](self.guest, self.node, TCP, packet[20:]), f"bad packet {frame[:48].hex()}")
        body = packet[20:]
        pseudo = self.guest.ip + self.node.ip + pack("!HH", TCP, len(body))
        check(ip["checksum"](pseudo + body) == 0, "bad checksum of a segment")
        source, port, sequence, acknowledgment, size, flags, window, _, urgent = unpack("!HHIIBBHHH", body[:20])
        check(size & 15 == 0 and urgent == 0, "reserved bits or urgent data")
        start = (size >> 4) * 4
        return Segment(source, port, sequence, acknowledgment, flags, window, body[20:start], body[start:])


class Client:
    """One connection of the peer, which sends what the script says and no more."""

    ports = iter(range(50000, 60000))

    def __init__(self, host, to=ECHO):
        self.host, self.to, self.port = host, to, next(self.ports)
        self.initial = secrets.randbits(32)
        self.next = (self.initial + 1) % 2**32
        self.expected = 0
        self.window = 65535
        self.room = 0
        host.clients[self.port] = self

    def send(self, flags=ACK, data=b"", at=None, options=b""):
        sequence = self.next if at is None else at
        header = pack("!HHIIBBHHH", self.port, self.to, sequence % 2**32, self.expected if flags & ACK else 0,
                      (20 + len(options)) << 2, flags, self.window, 0, 0) + options
        pseudo = self.host.node.ip + self.host.guest.ip + pack("!HH", TCP, len(header) + len(data))
        value = ip["checksum"](pseudo + header + data)
        body = header[:16] + pack("!H", value) + header[18:] + data
        self.host.send(ip["packet"](self.host.node, self.host.guest, TCP, body))

    def receive(self, timeout=2.0, reminders=False):
        """The guest's next segment, or None. One for another connection is an error."""
        segment = self.host.segment(timeout, reminders)
        if segment is not None:
            check((segment.source, segment.port) == (self.to, self.port), f"a segment for another: {segment}")
            check(not segment.data or offset(segment.sequence + len(segment.data), self.expected)
                  <= max(self.window, 1), "data beyond the window")
            self.room = segment.window
        return segment

    def expect(self, flags, data=b"", timeout=2.0):
        """Take a segment with just these flags and data, which acknowledges all that was sent."""
        segment = self.receive(timeout)
        check(segment is not None, f"no segment with flags {flags}")
        check((segment.flags & ~PSH, segment.sequence, segment.acknowledgment, segment.data)
              == (flags, self.expected, self.next, data), f"unexpected {segment}, wanted {flags} {data[:20]}")
        self.expected = (self.expected + len(data) + (1 if flags & FIN else 0)) % 2**32
        return segment

    def synchronize(self):
        self.send(SYN, at=self.initial, options=pack("!BBH", 2, 4, SEGMENT))

    def accept(self, timeout=2.0):
        """Take the answer to the SYN, without a word back."""
        segment = self.receive(timeout)
        check(segment is not None, "no answer to a SYN")
        check((segment.flags, segment.acknowledgment, segment.window, segment.options, segment.data)
              == (SYN | ACK, self.next, WINDOW, pack("!BBH", 2, 4, SEGMENT), b""), f"bad answer to a SYN: {segment}")
        self.expected = (segment.sequence + 1) % 2**32

    def connect(self):
        self.synchronize()
        self.accept()
        self.send()
        return self

    def say(self, data):
        """Send data without waiting for anything."""
        self.send(ACK | PSH, data)
        self.next = (self.next + len(data)) % 2**32

    def echo(self, data):
        """One segment there and one back, which carries the acknowledgment."""
        self.say(data)
        self.expect(ACK, data)
        self.send()

    def reset(self):
        self.send(RST)

    def settle(self):
        """Let late acknowledgments pass. None may carry anything new."""
        while (segment := self.receive(SETTLED, reminders=True)) is not None:
            check(segment.flags & ~PSH == ACK and offset(segment.sequence + len(segment.data), self.expected) <= 0,
                  f"unexpected {segment}")
            if segment.data:
                self.send()


def transfer(client, data, taken=0, lost=()):
    """Stream `data` through the echo out of order and partly twice, and check what comes back.

    The guest already has the first `taken` bytes. Its data segments counted in `lost` never arrive.
    Returns how many times the peer had to send again.
    """
    out = (client.next - taken) % 2**32
    back = client.expected
    sent = acknowledged = taken
    echoed, early = bytearray(), {}
    count = rounds = repeats = 0
    deadline = time.monotonic() + 30

    while len(echoed) < len(data) or acknowledged < len(data):
        check(time.monotonic() < deadline, f"the stream stopped at {len(echoed)} of {len(data)}")
        burst = []
        while (size := min(SEGMENT, len(data) - sent, acknowledged + client.room - sent)) > 0:
            if size < SEGMENT and sent + size < len(data) and sent > acknowledged:
                break
            burst.append((sent, size))
            sent += size
        if burst:
            rounds += 1
            if rounds % 2:
                burst.reverse()
            if rounds % 3 == 0:
                burst.append(burst[0])
        for start, size in burst:
            client.send(ACK, data[start:start + size], at=out + start)

        segment = client.receive(1.5, reminders=True)
        if segment is None:
            check(acknowledged < sent or len(echoed) < sent, "the guest waits for nothing")
            print(f"TCP: again from {acknowledged} of {sent}, window {client.room}", flush=True)
            repeats += 1
            sent = acknowledged
            continue

        check(segment.flags & ~PSH == ACK, f"unexpected {segment}")
        told = offset(segment.acknowledgment, out)
        check(acknowledged <= told <= len(data) or told < acknowledged, "an acknowledgment of nothing sent")
        acknowledged = max(acknowledged, told)
        sent = max(sent, acknowledged)
        if not segment.data:
            continue
        count += 1
        if count in lost:
            continue
        start = offset(segment.sequence, back)
        check(segment.data == data[max(start, 0):start + len(segment.data)], f"wrong bytes at {start}")
        early[start] = segment.data
        while (start := next((s for s in early if s <= len(echoed)), None)) is not None:
            piece = early.pop(start)
            echoed += piece[len(echoed) - start:]
        client.expected = (back + len(echoed)) % 2**32
        client.send(ACK, at=out + sent)

    client.next = (out + len(data)) % 2**32
    client.settle()
    return repeats


def cold_start(host):
    """The answer to the first SYN waits for the peer's address, and then goes at once."""
    client = Client(host)
    client.synchronize()
    host.expect_question()
    host.quiet(0.3, "a segment before the way was known")
    host.answer()
    client.accept(timeout=0.5)
    client.send()
    client.echo(b"cold")
    return client


def repetition(client):
    """An answer the peer never saw comes again, and not before a second has passed."""
    client.say(b"lost")
    first = client.receive()
    start = time.monotonic()
    check(first is not None and first.data == b"lost", "no echo to lose")
    client.expect(ACK, b"lost", timeout=3)
    waited = time.monotonic() - start
    check(waited >= FIRST_WAIT, f"sent again after {waited:.2f} s")
    client.send()
    client.settle()
    # The wait stays doubled until an answer can be timed again (RFC 6298, 5.7 and Karn's rule).
    client.echo(b"timed")


def closed_window(client):
    """A peer that takes nothing stops its own sending, is probed for as long as it answers, and then gets
    every byte. Its window opens with the answer to a probe, which no older segment can overtake."""
    data = secrets.token_bytes(4 * BUFFER)
    out, sent, acknowledged = client.next, 0, 0
    probes, repeats = [], 0
    client.window = 0
    deadline = time.monotonic() + 30

    while client.room > 0 or acknowledged < sent or len(probes) < PROBES:
        size = min(SEGMENT, acknowledged + client.room - sent)
        if size > 0:
            client.send(ACK, data[sent:sent + size], at=out + sent)
            sent += size
            if acknowledged + client.room > sent:
                continue
        segment = client.receive(1.5, reminders=True)
        if segment is None:
            check(time.monotonic() < deadline, f"silence behind a closed window, {len(probes)} probes")
            if acknowledged < sent:
                print(f"TCP: again from {acknowledged} of {sent}, window {client.room}", flush=True)
                repeats += 1
                sent = acknowledged
            continue
        acknowledged = max(acknowledged, offset(segment.acknowledgment, out))
        if segment.data:
            check(segment.sequence == client.expected and segment.data == data[:1], f"not a probe: {segment}")
            probes.append(time.monotonic())
            client.window = 0 if len(probes) < PROBES else 65535
            client.send(ACK, at=out + sent)
        check(sent <= 2 * BUFFER, "the guest takes more than its buffers hold")

    # The last pause is longer than the guest waits for an answer. Between probes it waits for none.
    for number, (one, other) in enumerate(zip(probes, probes[1:]), start=1):
        pause, wanted = other - one, 2**number * FIRST_WAIT
        check(wanted <= pause < wanted + 1.5, f"{pause:.2f} s after probe {number}, not twice the pause before")
    client.next = (out + sent) % 2**32
    return sent, repeats + transfer(client, data[:sent], taken=sent)


def closed_port(host):
    client = Client(host, to=CLOSED_PORT)
    client.synchronize()
    segment = client.receive()
    check(segment is not None and (segment.flags, segment.sequence, segment.acknowledgment)
          == (RST | ACK, 0, client.next), f"no refusal of a closed port: {segment}")


def sweep(host, client, others):
    """Reset connections, a few at a time: the guest has room for eight frames that it has not seen."""
    for start in range(0, len(others), 4):
        for one in others[start:start + 4]:
            one.reset()
        client.echo(b"swept")
    # The echo may have overtaken the last reset.
    host.quiet(0.2, "an answer to a reset")


def exhaustion(host, client):
    """With no place left a SYN is dropped, and the connections there are go on."""
    waiting = [Client(host) for _ in range(HALF_OPEN + 1)]
    for one in waiting[:-1]:
        one.synchronize()
        one.accept()
    waiting[-1].synchronize()
    host.quiet(0.2, "a place for one half-open connection too many")
    client.echo(b"still here")
    sweep(host, client, waiting[:-1])

    others = [Client(host).connect() for _ in range(PLACES - 1)]
    refused = Client(host)
    refused.synchronize()
    host.quiet(0.2, "a place for one connection too many")
    for number, one in enumerate([client, *others]):
        one.echo(b"place %d" % number)
    sweep(host, client, others)
    refused.synchronize()
    refused.accept()
    refused.reset()


def ending(host):
    """The peer's end of the stream comes with the last data, and the echo closes after that."""
    client = Client(host).connect()
    client.send(ACK | PSH | FIN, b"the end")
    client.next = (client.next + len(b"the end") + 1) % 2**32
    echoed = b""
    while True:
        segment = client.receive()
        check(segment is not None and segment.sequence == client.expected, f"no end of the stream: {segment}")
        check(segment.acknowledgment == client.next, f"the end is not acknowledged: {segment}")
        echoed += segment.data
        client.expected = (client.expected + len(segment.data) + (segment.flags & FIN)) % 2**32
        if segment.flags & FIN:
            break
    check(echoed == b"the end", f"lost at the end: {echoed}")
    client.send()
    host.quiet(SETTLED, "a segment after both ends")
    client.send(ACK, b"more")
    expect_reset(client)


def expect_reset(client, timeout=2.0):
    """A segment of a connection the guest does not know gets the one reset its sender believes."""
    segment = client.receive(timeout)
    check(segment is not None and (segment.flags, segment.sequence) == (RST, client.expected),
          f"no reset: {segment}")


def vanished_peer(host, survivor):
    """After an idle timeout the very next SYN can take the last place without a retry."""
    others = [Client(host).connect() for _ in range(PLACES - 2)]
    client = Client(host).connect()
    client.say(b"anyone?")
    first = client.receive()
    check(first is not None and first.data == b"anyone?", "no echo for a peer that goes")
    while (segment := client.receive(3.5)) is not None:
        check(segment.data == b"anyone?", f"unexpected {segment}")
    replacement = Client(host).connect()
    replacement.echo(b"reused")
    client.send()
    expect_reset(client)
    sweep(host, survivor, [*others, replacement])


def datagram(host, data, port=49152):
    source = ip["Node"](host.node.mac, host.node.ip, port)
    host.send(ip["udp"](source, host.guest, data))
    return ip["udp"](host.guest, source, data)


def end_life(host):
    """The guest's scenario goes on when the echo of a datagram has come back."""
    expected = datagram(host, b"done")
    check(host.line.frame(2) == expected, "no echo of the last datagram")


def converse(process, socket, guest, mac, folder):
    line = Line(process, socket, guest, folder)
    host = Host(line, mac)

    line.mark("tcp: ready 1")
    client = cold_start(host)
    vanished_peer(host, client)
    repeats = transfer(client, secrets.token_bytes(60000), lost=(5, 12))
    repetition(client)
    held, more = closed_window(client)
    repeats += more
    closed_port(host)
    exhaustion(host, client)
    ending(host)
    client.echo(b"before the crash")
    end_life(host)
    line.mark("tcp: fault armed 1")
    client.say(b"crash")
    line.mark("tcp: ready 2")
    line.frames.clear()

    # The new service has no neighbor, no connection, and a question that nobody answers at first.
    client.send()
    host.expect_question()
    host.expect_question()
    host.answer()
    expect_reset(client)
    client = Client(host).connect()
    repeats += transfer(client, secrets.token_bytes(20000))
    datagram(host, b"from an echo service", port=ECHO)
    host.quiet(SETTLED, "an answer to another echo service")
    end_life(host)

    status = line.finish()
    verdict = b"tcp: faulted, restarted, stopped, all pages, slots, stacks and waits returned\r\n"
    check(status == 0 and verdict in line.serial and b": BOOT PASS" in line.serial, f"bad verdict, exit {status}")
    print(f"TCP: host verified {host.segments} segments, sent again {repeats} times, "
          f"got {host.reminders} reminders, {held} bytes held behind a closed window")


if __name__ == "__main__":
    wire["main"](range(1), converse)
