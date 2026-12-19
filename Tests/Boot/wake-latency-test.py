"""Verify the guest log calculations against known deadlines and ranks."""

from pathlib import Path
import runpy
import unittest


measure = runpy.run_path(str(Path(__file__).with_name("wake-latency.py")))["measure"]


def fixture(hz=1000):
    lines = [f"OS: timer interrupt 27, counter at {hz} Hz, ticking at 100 Hz",
             "OS: cpus: 1 started, each ticking on its own timer", f"wake idle 1 {hz} 100 4"]
    for pair in range(100):
        start = 1000 * pair
        lines.append(f"sample {2 * pair} 5 {start} {start + 5 + pair} 1 0")
        lines.append(f"sample {2 * pair + 1} 15 {start + 200} {start + 215} 2 0")
    return lines + ["wake complete", "OS: BOOT PASS"]


class WakeLatencyTests(unittest.TestCase):
    def test_strict_misses_and_nearest_ranks(self):
        results = dict(measure(fixture(), "OS", 1, "idle"))
        self.assertEqual(results[5], (49, 94, 98, 99, 99, 89, 100, 0))
        self.assertEqual(results[15], (0, 0, 0, 0, 0, 0, 200, 0))

    def test_fractional_counter_interval_rounds_up(self):
        with self.assertRaisesRegex(SystemExit, "early return at sample 0"):
            dict(measure(fixture(1001), "OS", 1, "idle"))

    def test_repeated_and_lost_samples(self):
        lines = fixture()
        lines[4] = lines[3]
        with self.assertRaisesRegex(SystemExit, "invalid sample 1"):
            dict(measure(lines, "OS", 1, "idle"))
        del lines[4]
        with self.assertRaisesRegex(SystemExit, "incomplete sample series"):
            dict(measure(lines, "OS", 1, "idle"))


if __name__ == "__main__":
    unittest.main()
