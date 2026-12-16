"""Regression cases for the storage-only image and QEMU trace checks."""
import runpy
import tempfile
import unittest
from pathlib import Path

check = runpy.run_path(str(Path(__file__).with_name("unfit-disk.py")))["check"]
READ = "virtqueue_pop vq 0x10 elem 0x20 in_num 2 out_num 1\n"
WRITE = "virtqueue_pop vq 0x10 elem 0x21 in_num 1 out_num 2\n"


class UnfitDiskTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        root = Path(work.name)
        self.original = root / "before"
        self.disk = root / "after"
        self.log = root / "qemu.log"
        self.original.write_bytes(b"untouched")
        self.disk.write_bytes(self.original.read_bytes())
        self.log.write_text(READ)

    def test_one_queue_and_unchanged_bytes(self):
        self.log.write_text(READ + READ.replace("in_num 2", "in_num 1"))
        check(self.original, self.disk, self.log)

    def test_same_bytes_cannot_hide_a_write(self):
        self.log.write_text(READ + WRITE)
        with self.assertRaisesRegex(ValueError, "write"):
            check(self.original, self.disk, self.log)

    def test_even_the_former_scribe_area_must_be_unchanged(self):
        self.disk.write_bytes(b"Untouched")
        with self.assertRaisesRegex(ValueError, "contents changed"):
            check(self.original, self.disk, self.log)

    def test_incomplete_or_unrelated_evidence(self):
        for log in ["", "other trace\n", WRITE, READ + "virtqueue_pop\n", READ + READ.replace("0x10", "0x11")]:
            with self.subTest(log=log), self.assertRaises(ValueError):
                self.log.write_text(log)
                check(self.original, self.disk, self.log)


if __name__ == "__main__":
    unittest.main()
