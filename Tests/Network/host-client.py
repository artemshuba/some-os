"""Ordinary sockets of the host as clients of the network service, through QEMU's own user network.

QEMU takes the host's connection itself and opens another one to the guest, whose peer is thus the TCP of
libslirp. That a socket connects says nothing of the guest: only its bytes and the end of its stream do.
"""
from pathlib import Path
import runpy
import secrets
import selectors
import socket
import time

here = Path(__file__)
wire = runpy.run_path(str(here.with_name("wire.py")))
scenario = runpy.run_path(str(here.with_name("scenario.py")))
check, HOST = scenario["check"], wire["HOST"]

# The service's address and the ports of its two servers in the user network, whose own host is 10.0.2.2.
GUEST, ECHO, PROBE = "10.0.2.15", 7, 2007
# What has the stream probe send back every byte.
PROBE_ECHO = b"ECHO"

# A stream far longer than the guest's window of 5,840 bytes and all buffers on its way.
LONG, SHORT = 1 << 20, 1 << 16
# More than the buffers on the way can take from a client that does not read.
ENDLESS = 16 << 20
# Every socket's buffers, set so that the host does not let them grow with the stream.
SOCKET_BUFFER = 1 << 16
CHUNK = 1 << 16

# How many connections are opened at once, as many as may wait for the answer to their SYN.
TOGETHER = 4

# How long the guest may take for one step, and how long nothing moves once a stream has stopped.
PATIENCE = 40
STOPPED = 2.0


class Client:
    """One connection of the host, which writes `data` and reads what comes back at the same time."""

    def __init__(self, machine, port, data, reads=True, ends=True):
        self.machine, self.data, self.reads, self.ends = machine, data, reads, ends
        self.sent = self.mask = 0
        self.echoed = bytearray()
        self.sent_at_first_echo = None
        self.finished = self.refused = False
        self.moved = time.monotonic()
        self.socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        for option in (socket.SO_RCVBUF, socket.SO_SNDBUF):
            self.socket.setsockopt(socket.SOL_SOCKET, option, SOCKET_BUFFER)
        # Only QEMU answers here, at once.
        self.socket.connect((HOST, port))
        self.socket.setblocking(False)
        self.watch()

    def watch(self):
        """Ask for the events that this client can use now."""
        wanted = 0 if self.finished else (
            (selectors.EVENT_READ if self.reads else 0)
            | (selectors.EVENT_WRITE if self.sent < len(self.data) else 0))
        events = self.machine.events
        if self.mask and not wanted:
            events.unregister(self.socket)
        elif wanted and not self.mask:
            events.register(self.socket, wanted, self.serve)
        elif wanted != self.mask:
            events.modify(self.socket, wanted, self.serve)
        self.mask = wanted

    def serve(self, ready):
        self.moved = time.monotonic()
        if ready & selectors.EVENT_READ:
            self.read()
        if ready & selectors.EVENT_WRITE and not self.finished:
            self.sent += self.socket.send(self.data[self.sent:self.sent + CHUNK])
            self.end_if_done()
        self.watch()

    def read(self):
        try:
            chunk = self.socket.recv(CHUNK)
        except ConnectionResetError:
            self.finished = self.refused = True
            return
        if not chunk:
            self.finished = True
            return
        if self.sent_at_first_echo is None:
            self.sent_at_first_echo = self.sent
        start = len(self.echoed)
        check(chunk == self.data[start:start + len(chunk)], f"wrong bytes after {start}")
        self.echoed += chunk

    def end_if_done(self):
        """The end of the client's stream follows its last byte. The other direction stays open."""
        if self.ends and self.sent == len(self.data):
            self.socket.shutdown(socket.SHUT_WR)

    def say(self, more):
        """Write `more` when there is room."""
        self.data += more
        self.watch()

    def resume(self):
        """Read at last, and write no more than went out so far."""
        self.data = self.data[:self.sent]
        self.reads = self.ends = True
        self.end_if_done()
        self.watch()

    def verify(self):
        """Every byte came back, and then the end of the stream."""
        how = "a reset" if self.refused else "an end"
        check(self.finished and not self.refused and len(self.echoed) == len(self.data),
              f"cut short: {how} after {len(self.echoed)} of {len(self.data)} bytes")
        self.socket.close()


def wait(machine, condition, what):
    """Run the machine and the clients until `condition` holds."""
    deadline = time.monotonic() + PATIENCE
    while not condition():
        check(time.monotonic() < deadline, f"{what} does not come")
        machine.run(0.1)


def complete(machine, clients, what):
    """Run the streams of `clients` to their ends, and say how long they took."""
    start = time.monotonic()
    wait(machine, lambda: all(client.finished for client in clients), f"the end of {what}")
    for client in clients:
        client.verify()
    total = sum(len(client.data) for client in clients)
    print(f"TCP: {what}, {total} bytes each way in {time.monotonic() - start:.2f} s", flush=True)


def long_stream(machine, port):
    client = Client(machine, port, secrets.token_bytes(LONG))
    complete(machine, [client], "a long stream")
    check(client.sent_at_first_echo < LONG, "nothing came back before all was written")


def idle_reader(machine, port, probe):
    """A client that does not read stops its own stream, and no other of its server or of another one. It
    loses nothing of it."""
    idle = Client(machine, port, secrets.token_bytes(ENDLESS), reads=False)
    wait(machine, lambda: time.monotonic() - idle.moved > STOPPED, "the stop of a stream that nobody reads")
    check(0 < idle.sent < ENDLESS, f"the stream that nobody reads took {idle.sent} bytes")
    complete(machine, [Client(machine, port, secrets.token_bytes(LONG))], "a stream beside an idle reader")
    complete(machine, [Client(machine, probe, PROBE_ECHO + secrets.token_bytes(LONG))],
             "a stream to another server beside an idle reader")
    idle.resume()
    complete(machine, [idle], "the stream of the idle reader")


def end_life(port):
    """The guest's scenario goes on once its service has had a datagram."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sender:
        sender.sendto(b"done", (HOST, port))


def converse(machine, ports):
    port, probe = ports
    machine.mark("tcp: ready 1")
    long_stream(machine, port)
    idle_reader(machine, port, probe)
    complete(machine, [Client(machine, port, secrets.token_bytes(LONG // TOGETHER)) for _ in range(TOGETHER)],
             f"{TOGETHER} streams at once")

    # A connection that is open when the driver faults. Its next bytes have the guest send, and fault.
    left = Client(machine, port, b"before", ends=False)
    wait(machine, lambda: left.echoed == left.data, "the echo before the fault")
    end_life(port)
    machine.mark("tcp: fault armed 1")
    left.say(b"during")

    # The last frame may still have gone out. The next life does not know the connection, and says so.
    machine.mark("tcp: ready 2")
    left.say(b"after")
    wait(machine, lambda: left.finished, "the end of a connection of the life before")
    check(len(left.echoed) <= len(b"beforeduring"), "an echo on a connection of the life before")
    left.socket.close()

    complete(machine, [Client(machine, port, secrets.token_bytes(SHORT))], "a stream after the restart")
    end_life(port)
    machine.finish()


def free_port():
    """A port that neither TCP nor UDP uses on the loopback interface."""
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as stream, \
            socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as datagram:
        stream.bind((HOST, 0))
        try:
            datagram.bind(stream.getsockname())
        except OSError as error:
            raise FileExistsError("no port for both") from error
        return stream.getsockname()[1]


def run(qemu, kernel, point, flags, order, talk, domain_faults):
    """Boot the kernel with its interface on QEMU's user network, where only the ports of the echo and of
    the probe can be reached."""
    folder, mac = wire["prepare"](kernel, "host-client", order)
    for attempt in range(wire["ATTEMPTS"]):
        try:
            port, probe = free_port(), free_port()
            if port == probe:
                raise FileExistsError("the same port twice")
            forwards = [f"hostfwd={kind}:{HOST}:{port}-{GUEST}:{ECHO}" for kind in ("tcp", "udp")]
            forwards.append(f"hostfwd=tcp:{HOST}:{probe}-{GUEST}:{PROBE}")
            wire["boot"](qemu, kernel, point, flags, order,
                         f"user,id=wire,restrict=on,ipv6=off,{','.join(forwards)}", mac,
                         folder, lambda process: talk(scenario["Scenario"](process, folder), (port, probe)),
                         domain_faults)
        except FileExistsError:
            if attempt == wire["ATTEMPTS"] - 1:
                raise
            continue
        return


if __name__ == "__main__":
    wire["main"](range(1), converse, run)
