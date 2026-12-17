"""Reproduce the two possible orders of serial EOF and the last guest datagram."""
import contextlib
import io
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import Mock, patch

peer = runpy.run_path(str(Path(__file__).with_name("wire.py")))
MAC = bytes.fromhex("525400120001")
GUEST = ("127.0.0.1", 1)
SERIAL = (b"net: features 0x0000000100000020 queues 64 64\r\nnet: fault-ready\r\nnet: waiting\r\n"
          b"net: pause\r\nnet: receiver closed\r\nnet: one more\r\n"
          b"net: RX 274 delivered 261 dropped 13 TX 261\r\n"
          b"net: stopped, faulted, restarted, all pages, slots, stacks and lines returned\r\n"
          b"someOS: BOOT PASS\r\n")


def replay(*, fault=1, late=1, duplicate=False):
    process, wire = Mock(), Mock()
    process.wait.return_value = 0
    frames = [301] * fault + list(range(261)) + ([260] if duplicate else [])
    wire.recvfrom.side_effect = [(peer["packet"](MAC, i, True), GUEST) for i in frames] + [BlockingIOError()]
    serial_event = [(Mock(fileobj=process.stdout), 1)]
    data_event = [(Mock(fileobj=wire), 1)]
    count = fault + 261 - late
    with patch("selectors.DefaultSelector") as selector, patch("os.read", side_effect=[SERIAL, b""]), \
            tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
        events = selector.return_value.__enter__.return_value
        events.select.side_effect = [serial_event] + [data_event] * count + [serial_event]
        events.get_map.side_effect = [True] * (count + 2) + [False]
        peer["exchange"](process, wire, GUEST, MAC, Path(folder))


class VerdictTests(unittest.TestCase):
    def test_reset_can_cancel_one_transmission(self):
        replay(fault=0, late=0)
        replay(fault=1, late=1)

    def test_reset_cannot_duplicate_a_transmission(self):
        with self.assertRaisesRegex(RuntimeError, "bad frame"):
            replay(fault=2)

    def test_serial_eof_does_not_hide_an_extra_frame(self):
        for late in (0, 1):
            with self.subTest(late=late), self.assertRaisesRegex(RuntimeError, "bad frame"):
                replay(late=late, duplicate=True)


if __name__ == "__main__":
    unittest.main()
