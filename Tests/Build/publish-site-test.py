"""Check what the host's publishing tool says of a change whose answer is lost, with a guest that follows a script."""
import contextlib
import hashlib
from pathlib import Path
import runpy
import socket
import subprocess
import sys
import threading
import unittest

TOOL = Path("Tools/publish-site.py")
tool = runpy.run_path(str(TOOL))
form = runpy.run_path("Tools/site-format.py")

FILES = [("/index.html", "text/html", b"<p>ours</p>")]
OURS = hashlib.sha256(form["file_list"](FILES)).hexdigest()
BEFORE, OTHER = "a" * 64, "b" * 64

# How often the guest looks whether the test is over.
PAUSE = 0.05

# How the guest loses an answer: the connection ends without one, or its store went away in the commit.
LOSSES = (None, "unknown 7")


class ScriptedGuest:
    """Takes one request on a connection and gives the next answer, or ends without one when that is None or there is
    none left."""

    def __init__(self, answers):
        self.answers, self.requests = list(answers), []
        self.over = threading.Event()
        self.listener = socket.create_server(("127.0.0.1", 0))
        self.listener.settimeout(PAUSE)
        self.port = self.listener.getsockname()[1]
        self.thread = threading.Thread(target=self.serve)

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *_):
        self.over.set()
        self.thread.join()
        self.listener.close()

    def serve(self):
        while not self.over.is_set():
            with contextlib.suppress(TimeoutError):
                stream, _ = self.listener.accept()
                with stream:
                    stream.settimeout(None)
                    self.requests.append(b"".join(iter(lambda: stream.recv(65536), b"")))
                    if answer := self.answers.pop(0) if self.answers else None:
                        stream.sendall(answer.encode() + b"\n")

    @property
    def actions(self):
        """What each request asked for."""
        return [form["HEAD"].unpack_from(request)[1] for request in self.requests]


class PublishSiteTests(unittest.TestCase):
    ASKED_ONCE = [form["STATE"], form["ROLL_BACK"], form["STATE"]]

    def test_a_rollback_without_an_answer_does_not_take_another_change_for_its_own(self):
        for loss in LOSSES:
            with self.subTest(loss=loss), ScriptedGuest([f"current 7 {BEFORE}", loss, f"current 8 {OTHER}"]) as guest:
                with self.assertRaisesRegex(tool["PublisherError"], "revision 8 now"):
                    tool["roll_back"](port=guest.port)
                self.assertEqual(guest.actions, self.ASKED_ONCE)

    def test_a_change_that_did_not_happen_is_told(self):
        for loss in LOSSES:
            with self.subTest(loss=loss), ScriptedGuest([f"current 7 {BEFORE}", loss, f"current 7 {BEFORE}"]) as guest:
                with self.assertRaisesRegex(tool["PublisherError"], "nothing was published"):
                    tool["roll_back"](port=guest.port)
                self.assertEqual(guest.actions, self.ASKED_ONCE)

    def test_an_answer_is_taken_at_its_word(self):
        with ScriptedGuest([f"current 7 {BEFORE}", "published 8"]) as guest:
            self.assertEqual(tool["roll_back"](port=guest.port), 8)
        # Whoever publishes next does not make this change undone.
        with ScriptedGuest([f"current 7 {BEFORE}", "published 8", f"current 9 {OTHER}"]) as guest:
            self.assertEqual(tool["publish"](FILES, guest.port), (8, True))

    def test_a_publication_without_an_answer_is_known_by_its_list(self):
        for loss in LOSSES:
            with self.subTest(loss=loss), ScriptedGuest([f"current 7 {BEFORE}", loss, f"current 8 {OURS}"]) as guest:
                self.assertEqual(tool["publish"](FILES, guest.port), (8, True))
            with self.subTest(loss=loss), ScriptedGuest([f"current 7 {BEFORE}", loss, f"current 8 {OTHER}"]) as guest:
                with self.assertRaisesRegex(tool["PublisherError"], "revision 8 now"):
                    tool["publish"](FILES, guest.port)

    def test_a_number_that_no_revision_has_is_refused_before_anything_is_asked(self):
        for number in (-1, 0, 2**64 - 1, 2**64):
            with self.subTest(number=number), ScriptedGuest([f"current 7 {BEFORE}", "published 8"]) as guest:
                done = subprocess.run([sys.executable, "-I", TOOL, "--port", str(guest.port), "rollback", str(number)],
                                      stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60)
                self.assertNotEqual(done.returncode, 0, done.stdout)
                self.assertIn("no revision has the number", done.stdout)
                self.assertEqual(guest.requests, [])


if __name__ == "__main__":
    unittest.main()
