"""Check that a second launch cannot replace an image published while it prepared its own."""

import importlib.util
import pathlib
import tempfile
from unittest.mock import patch


def check():
    """Let another creator finish as soon as the first starts building the fresh marker."""
    tool = pathlib.Path(__file__).resolve().parents[2] / "Tools" / "disk-image.py"
    spec = importlib.util.spec_from_file_location("disk_image", tool)
    disk = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(disk)
    mark = disk.mark
    size = disk.byte_count("4M")

    with tempfile.TemporaryDirectory() as directory:
        path = pathlib.Path(directory) / "disk.img"
        sentinel = b"the first boot has written here"

        def publish_other(first, count):
            with path.open("xb") as file:
                file.write(sentinel)
                file.truncate(size)

            return mark(first, count)

        with patch.object(disk, "mark", publish_other):
            result = disk.keep(str(path), size)

        with path.open("rb") as file:
            if result != 0 or file.read(len(sentinel)) != sentinel:
                raise SystemExit("DISK: keep replaced the image that appeared during creation")

        if list(path.parent.iterdir()) != [path]:
            raise SystemExit("DISK: keep left an unfinished image")

        print("DISK: keep preserved the image that appeared during creation")


if __name__ == "__main__":
    check()
