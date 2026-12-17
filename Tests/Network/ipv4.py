"""Independent packet encoder and scripted peer for the two IPv4 service lives."""
from struct import pack, unpack

HOST_IP = bytes((10, 0, 2, 7))
GUEST_IP = bytes((10, 0, 2, 15))
BROADCAST = b"\xff" * 6


def checksum(data):
    data += bytes(len(data) % 2)
    total = sum(unpack(f"!{len(data) // 2}H", data))
    while total >> 16:
        total = (total & 65535) + (total >> 16)
    return total ^ 65535


def ethernet(source, destination, kind, packet):
    # Nonzero input padding must never turn up in a reply.
    padding = b"\xa5" if source.ip == HOST_IP else b"\0"
    return (destination + source.mac + pack("!H", kind) + packet).ljust(60, padding)


def arp(source, target, reply=False):
    header = pack("!HHBBH", 1, 0x0800, 6, 4, 2 if reply else 1)
    body = source.mac + source.ip + (target.mac if reply else bytes(6)) + target.ip
    return ethernet(source, target.mac if reply else BROADCAST, 0x0806, header + body)


def packet(source, target, protocol, data):
    header = pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(data), 0, 0x4000, 64, protocol, 0, source.ip, target.ip)
    header = header[:10] + pack("!H", checksum(header)) + header[12:]
    return ethernet(source, target.mac, 0x0800, header + data)


def udp(source, target, data, corrupt=False):
    size = 8 + len(data)
    pseudo = source.ip + target.ip + pack("!HH", 17, size)
    ports = pack("!HHH", source.port, target.port, size)
    value = checksum(pseudo + ports + bytes(2) + data) or 65535
    if corrupt:
        value = 1 if value != 1 else 2
    return packet(source, target, 17, ports + pack("!H", value) + data)


def ping(source, target, number):
    kind = bytes((8 if source.ip == HOST_IP else 0, 0))
    data = pack("!HH", 0x7a02, number) + b"odd\0!"
    return packet(source, target, 1, kind + pack("!H", checksum(kind + bytes(2) + data)) + data)


class Node:
    def __init__(self, mac, ip, port):
        self.mac, self.ip, self.port = mac, ip, port


def script(host, guest, send):
    """Yield serial markers as strings and exact wire expectations as bytes."""
    for life in (1, 2):
        yield f"ip: ready {life}"
        cold = bytes([life, 0, 255])
        send(udp(host, guest, cold))
        yield arp(guest, host)
        send(arp(host, guest, reply=True))
        yield udp(guest, host, cold)
        send(arp(host, guest))
        yield arp(guest, host, reply=True)

        send(udp(host, guest, b"discard", corrupt=True))
        send(ping(host, guest, life))
        yield ping(guest, host, life)
        large = bytes((i + life) % 256 for i in range(1472))
        send(udp(host, guest, large))
        yield udp(guest, host, large)

        yield f"ip: expired {life}"
        held = b"expired" + bytes([life])
        send(udp(host, guest, held))
        yield arp(guest, host)
        # No input between attempts. Only a deadline can prompt this retry.
        yield arp(guest, host)
        send(arp(host, guest, reply=True))
        yield udp(guest, host, held)
        send(ping(host, guest, life + 2))
        yield ping(guest, host, life + 2)
    yield "ip: two clean lives"


class IPv4Peer:
    def __init__(self, peer, mac, send):
        self.steps = script(Node(peer, HOST_IP, 49152), Node(mac, GUEST_IP, 7), send)
        self.expected = next(self.steps)
        self.verified = 0

    def advance(self, serial):
        while isinstance(self.expected, str) and self.expected.encode() + b"\r\n" in serial:
            self.expected = next(self.steps, None)

    def accept(self, data):
        if self.expected != data:
            raise RuntimeError(f"bad IPv4 exchange at frame {self.verified + 1}: {data[:48].hex()}")
        self.verified += 1
        self.expected = next(self.steps, None)

    def finish(self, serial):
        self.advance(serial)
        if self.expected is not None or self.verified != 18:
            raise RuntimeError(f"incomplete IPv4 exchange after {self.verified} frames")
        print(f"IPv4: host verified {self.verified} frames across driver restart")
