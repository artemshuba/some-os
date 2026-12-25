"""Check the product tests' handling of serial replies and concurrent work."""
from pathlib import Path
import runpy
import unittest
from unittest.mock import Mock

product = runpy.run_path(str(Path(__file__).with_name("product.py")))
name, banner, prompt, fixture = (product[key] for key in ("name", "banner", "prompt", "fixture"))
summary = banner + "\nKeyboard: Serial only"
boot = "\n".join([fixture["APPLICATION"], fixture["LOADED"], f"{name}: running on aarch64 at EL1",
                  f"{name}: translation on:", f"{name}: page frames:", f"{name}: timer interrupt",
                  f"{name}: virtio: entropy at 0x000000000a003e00, block at none, gpu at none, "
                  "boot disk at 0x000000000a003c00",
                  f"{name}: cpus: 2 started, each ticking on its own timer", f"{name}: scheduler online",
                  summary, "Type help for commands.", prompt])
replies = {
    "about": summary, "version": banner, "help": product["help_text"]().rstrip("\n"), "greet Ada": "Hello, Ada!",
    'greet "Ada Lovelace"': "Hello, Ada Lovelace!", 'greet ""': "Hello, !",
    "greet a b": "usage: greet [name]\ngreet: exited with 2",
    "count a": "usage: count\ncount: exited with 2", "version | count": "1",
    "version | missing": "missing: Unknown command. Type help for commands.", "shutdown": "Powering off",
}
paste = b"greet\r\nAda\r\nversion\r\n"
answers = f"greet\nWhat is your name?\nAda\nHello, Ada!\n{prompt}", f"version\n{banner}\n{prompt}"


class Port:
    """A serial port of a system that answers correctly, at most `size` bytes a read."""

    def __init__(self, size):
        self.size = size
        self.pending = self.encode(boot)

    @staticmethod
    def encode(text):
        return text.replace("\n", "\r\n").encode()

    def sendall(self, data):
        if data == paste:
            self.pending += self.encode("".join(answers))
        else:
            command = data.decode().rstrip("\r")
            reply = replies.get(command, "Unknown command. Type help for commands.")
            self.pending += self.encode(f"{command}\n{reply}\n{prompt}")

    def recv(self, limit):
        assert self.pending, "the test lost a reply it had read"
        count = min(limit, self.size)
        chunk, self.pending = self.pending[:count], self.pending[count:]
        return chunk


class ProductTests(unittest.TestCase):
    def test_file_start_distinguishes_initial_failure_from_lost_capacity(self):
        check_start = runpy.run_path("Tests/UEFI/site-faults.py")["check_file_start"]
        stream = Mock()
        stream.recv.side_effect = [b"HTTP/", b"1.1 ", b"200 OK\r\n"]
        check_start(stream, 1, 0)
        for replies in ([b""], [b"HTTP/1.1", b""], [b"HTTP/1.1 503 Service Unavailable"], [ConnectionResetError()]):
            with self.subTest(replies=replies):
                stream.recv.side_effect = replies
                with self.assertRaisesRegex(RuntimeError, "before any clients left: group 1, file 1"):
                    check_start(stream, 0, 0)
                stream.recv.side_effect = replies
                with self.assertRaisesRegex(RuntimeError, "after 8 clients left at once: group 2, file 3"):
                    check_start(stream, 1, 2)

    def test_program_must_finish_during_one_response(self):
        check_overlap = runpy.run_path("Tests/UEFI/shared-disk.py")["check_overlap"]
        responses = [(1, 4), (7, 10)]
        for command in [(0, 1), (2, 5), (4, 6), (5, 8), (2, 9), (10, 11)]:
            with self.subTest(command=command), self.assertRaisesRegex(RuntimeError, "no program started"):
                check_overlap([command], responses)
        check_overlap([(2, 5), (8, 9)], responses)

    def test_reply_of_a_paste_in_one_read_and_in_many(self):
        for size in (1, 7, 8192):
            with self.subTest(size=size):
                product["interact"](Port(size), False, False)


if __name__ == "__main__":
    unittest.main()
