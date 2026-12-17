"""Checks `Tools/check-breakages.py` on a small tree of its own: every end it tells apart, what it refuses,
and that it only reads the tree it works for.

Usage: python3 -I Tests/Build/breakages-test.py   (`make test-harness` runs it)
"""

import contextlib
import importlib.util
import io
import os
import pathlib
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

TOOL = pathlib.Path(__file__).resolve().parents[2] / "Tools" / "check-breakages.py"

# The small tree: a source, and a Makefile whose build and tests look for words in it. `test-slow` says which
# process it is and then waits, so that a run can be stopped in the middle of a step.
SOURCE = "counts\nwakes\nbuilds\ntwin\ntwin\n"
MAKEFILE = """\
build:
\t@grep -q builds source.txt || { echo 'error: it does not build'; exit 1; }

test:
\t@grep -q wakes source.txt || { echo 'LOST WAKE'; exit 1; }
\t@grep -q counts source.txt || { echo 'WRONG COUNT'; exit 1; }
\t@echo 'all is well'

test-slow:
\t@grep -q wakes source.txt || { echo 'LOST WAKE'; echo $$$$ > ../slow-pid.txt; exec sleep 60; }
"""

# How long a test waits for the tool to reach a step, or to end.
WAIT_SECONDS = 20


def breakage(old, new, sign="LOST WAKE", test="test", file="source.txt"):
    """The text of a breakage that puts `new` in place of `old`."""
    return (
        f"why: Something is lost.\nfile: {file}\nbuild: build\ntest: {test}\nsign: {sign}\n"
        f"--- old\n{old}--- new\n{new}"
    )


class BreakagesTest(unittest.TestCase):
    """Each test has a tree with some breakages, and runs the tool in it."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = pathlib.Path(directory.name).resolve()
        self.tree, self.work = root / "tree", root / "work"
        (self.tree / "Breakages").mkdir(parents=True)
        (self.tree / "source.txt").write_text(SOURCE)
        (self.tree / "Makefile").write_text(MAKEFILE)
        subprocess.run(["git", "init", "--quiet"], cwd=self.tree, check=True)

    # MARK: - Helpers

    def add(self, name, text):
        """Adds a breakage to the tree."""
        (self.tree / "Breakages" / f"{name}.txt").write_text(text)

    def command(self, *names):
        """The command that tries the tree's breakages, or those called `names`."""
        return [sys.executable, "-I", str(TOOL), "Breakages", str(self.work), *names]

    def run_tool(self, *names):
        """Runs the tool to its end: its exit status, and all it printed."""
        result = subprocess.run(
            self.command(*names), cwd=self.tree, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
            timeout=WAIT_SECONDS
        )
        return result.returncode, result.stdout

    def contents(self):
        """Every file of the tree but git's, with its bytes, its mode and when it was written."""
        return {
            path: (path.read_bytes(), path.stat().st_mode, path.stat().st_mtime_ns)
            for path in self.tree.rglob("*") if path.is_file() and ".git" not in path.parts
        }

    def start_and_wait_for_the_slow_step(self):
        """Starts the tool on a breakage whose test waits; returns it, and the process that waits."""
        self.add("slow", breakage("wakes\n", "", test="test-slow"))
        tool = subprocess.Popen(
            self.command("slow"), cwd=self.tree, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
        )
        pid_file = self.work / "slow-pid.txt"
        deadline = time.monotonic() + WAIT_SECONDS

        while not (pid_file.exists() and pid_file.read_text().strip()):
            self.assertLess(time.monotonic(), deadline, "the slow step never started")
            time.sleep(0.05)

        return tool, int(pid_file.read_text())

    def assert_ends(self, end, text, *expected):
        """Requires that the breakage `text` ends as `end`, with the exit status to match."""
        self.add("one", text)
        status, output = self.run_tool()
        self.assertEqual(status, 0 if end == "caught" else 1, output)
        self.assertIn(f"BREAKAGES: {end:<10} one", output)

        for part in expected:
            self.assertIn(part, output)

    def assert_is_gone(self, process):
        """Requires that no process has the number `process`, within the time a killed one takes to go."""
        deadline = time.monotonic() + WAIT_SECONDS

        while time.monotonic() < deadline:
            try:
                os.kill(process, 0)
            except ProcessLookupError:
                return

            time.sleep(0.05)

        self.fail(f"process {process} still runs")

    # MARK: - The ends

    def test_a_breakage_the_test_names_is_caught(self):
        self.assert_ends("caught", breakage("wakes\n", ""), "1 of 1 caught")

    def test_lines_that_are_gone_are_stale(self):
        self.assert_ends("stale", breakage("sleeps\n", ""), "has the old lines 0 times")

    def test_lines_that_are_there_twice_are_stale(self):
        self.assert_ends("stale", breakage("twin\n", ""), "has the old lines 2 times")

    def test_a_part_of_a_line_is_stale(self):
        self.assert_ends("stale", breakage("akes\n", ""), "has the old lines 0 times")

    def test_a_file_that_is_gone_is_stale(self):
        self.assert_ends("stale", breakage("wakes\n", "", file="gone.txt"), "gone.txt has the old lines 0 times")

    def test_a_file_only_in_the_copy_is_stale(self):
        copy = self.work / "tree"
        copy.mkdir(parents=True)
        (copy / "generated.txt").write_text(SOURCE)
        self.assert_ends("stale", breakage("wakes\n", "", file="generated.txt"), "has the old lines 0 times")

    def test_a_copy_that_does_not_build_is_told_apart(self):
        self.assert_ends("not built", breakage("builds\n", ""), "error: it does not build")

    def test_a_failure_without_the_sign_is_not_caught(self):
        self.assert_ends("wrong sign", breakage("counts\n", ""), "WRONG COUNT", "0 of 1 caught")

    def test_a_breakage_the_test_passes_survives(self):
        self.assert_ends("survived", breakage("twin\ntwin\n", "twin\n"), "Something is lost.")

    def test_a_test_that_hangs_after_its_sign_is_stopped_and_not_caught(self):
        self.add("slow", breakage("wakes\n", "", test="test-slow"))
        spec = importlib.util.spec_from_file_location("check_breakages", TOOL)
        tool = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(tool)
        before = pathlib.Path.cwd()
        self.addCleanup(os.chdir, before)
        os.chdir(self.tree)
        printed = io.StringIO()

        with patch.object(tool, "STEP_TIMEOUT_SECONDS", 1), contextlib.redirect_stdout(printed):
            self.assertFalse(tool.check(pathlib.Path("Breakages"), self.work, []), printed.getvalue())

        self.assertIn("wrong sign slow", printed.getvalue())
        self.assertIn("stopped after 1 seconds", printed.getvalue())
        self.assert_is_gone(int((self.work / "slow-pid.txt").read_text()))

    # MARK: - What is refused

    def test_an_intact_copy_that_fails_is_refused(self):
        (self.tree / "source.txt").write_text("builds\ncounts\n")
        self.add("one", breakage("counts\n", ""))
        status, output = self.run_tool()
        self.assertEqual(status, 1)
        self.assertIn("the intact copy fails `make test`", output)

    def test_a_sign_the_intact_copy_prints_is_refused(self):
        self.add("one", breakage("wakes\n", "", sign="all is well"))
        status, output = self.run_tool()
        self.assertEqual(status, 1)
        self.assertIn("the intact copy prints its sign too", output)

    def test_a_breakage_written_wrong_is_refused(self):
        good = breakage("wakes\n", "")
        wrong = {
            "has no sign": good.replace("sign: LOST WAKE\n", ""),
            "is not one of its fields": good.replace("why:", "because:"),
            "needs old lines": good.replace("wakes\n", ""),
            "changes nothing": breakage("wakes\n", "wakes\n"),
        }

        for reason, text in wrong.items():
            with self.subTest(reason):
                self.add("one", text)
                status, output = self.run_tool()
                self.assertEqual(status, 1)
                self.assertIn(reason, output)

    def test_an_unknown_name_is_refused(self):
        self.add("one", breakage("wakes\n", ""))
        status, output = self.run_tool("two")
        self.assertEqual(status, 1)
        self.assertIn("no breakage is called two; there are one", output)

    def test_a_file_the_tree_lost_stops_the_run(self):
        self.add("one", breakage("wakes\n", ""))
        (self.tree / "extra.txt").write_text("extra\n")
        self.assertEqual(self.run_tool()[0], 0)
        (self.tree / "extra.txt").unlink()
        status, output = self.run_tool()
        self.assertEqual(status, 1)
        self.assertIn("the tree no longer has what the copy", output)
        self.assertTrue((self.work / "tree" / "extra.txt").exists())

    # MARK: - What is left behind

    def test_the_copy_keeps_the_sources_line_endings(self):
        original = SOURCE.replace("\n", "\r\n").encode()
        (self.tree / "source.txt").write_bytes(original)
        self.assert_ends("caught", breakage("wakes\n", ""))
        self.assertEqual((self.work / "tree" / "source.txt").read_bytes(), original)

    def test_the_tree_is_only_read(self):
        self.add("caught", breakage("wakes\n", ""))
        self.add("survives", breakage("twin\ntwin\n", "twin\n"))
        before = self.contents()
        self.run_tool()
        self.assertEqual(self.contents(), before)
        self.assertEqual((self.work / "tree" / "source.txt").read_text(), SOURCE)

    def test_a_changed_tree_is_copied_again(self):
        self.add("one", breakage("wakes\n", ""))
        self.assertEqual(self.run_tool()[0], 0)
        (self.tree / "source.txt").write_text("more\n" + SOURCE)
        self.assertEqual(self.run_tool()[0], 0)
        self.assertEqual((self.work / "tree" / "source.txt").read_text(), "more\n" + SOURCE)

    def test_a_run_that_is_ended_stops_its_step_and_puts_the_copy_back(self):
        tool, step = self.start_and_wait_for_the_slow_step()
        before = self.contents()
        tool.terminate()
        self.assertEqual(tool.wait(timeout=WAIT_SECONDS), 128 + signal.SIGTERM)
        self.assert_is_gone(step)
        self.assertEqual((self.work / "tree" / "source.txt").read_text(), SOURCE)
        self.assertEqual(self.contents(), before)

    def test_what_a_killed_run_left_broken_is_put_right(self):
        tool, step = self.start_and_wait_for_the_slow_step()
        tool.kill()
        tool.wait(timeout=WAIT_SECONDS)
        os.kill(step, signal.SIGKILL)
        self.assertNotEqual((self.work / "tree" / "source.txt").read_text(), SOURCE)
        self.add("one", breakage("wakes\n", ""))
        status, output = self.run_tool("one")
        self.assertEqual(status, 0, output)


if __name__ == "__main__":
    unittest.main()
