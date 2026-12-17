"""Exercise selection and dispatch using temporary Git repositories and a recording runner."""
import os
from pathlib import Path
import re
import runpy
import shlex
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "Tools/test-plan.py"
planner = runpy.run_path(str(TOOL))
plan = planner["plan"]


class SelectionTests(unittest.TestCase):
    def test_inventory(self):
        makefile = (ROOT / "Makefile").read_text()
        rules = re.findall(r"^([a-z][a-z0-9-]*(?: [a-z0-9-]+)*):(?: |$)", makefile, re.M)
        available = {name for rule in rules for name in rule.split()}
        self.assertFalse(set(planner["GUESTS"]) - available)
        for targets in planner["RULES"].values():
            self.assertFalse(targets - available)

        steps = makefile.split("\ntest:\n")[1].split("\n\n")[0]
        direct = re.findall(r"--no-print-directory (test[\w-]+)", steps)
        self.assertFalse(planner["DIRECT"] - set(direct) - {"test-console-host"})
        no_guest = {"test-harness", "test-host", "test-fixture", "test-store-images", "test-hosted-seam",
                    "test-kernels", "test-exception-paths", "test-boot-stub-exclusives"}
        self.assertEqual(sum(planner["STORAGE"].get(goal, 1) for goal in direct if goal not in no_guest),
                         planner["GUESTS"]["test"])
        self.assertEqual(sum(planner["STORAGE"].values()), 27)
        loader = (ROOT / "Loader/Makefile").read_text()
        children = re.search(r"^test-uefi-kernel: (.*)$", loader, re.M)[1].split()
        self.assertEqual(set(children), planner["PRODUCT"])
        self.assertEqual(sum(planner["GUESTS"][goal] for goal in children), planner["GUESTS"]["test-uefi-kernel"])

    def test_no_changes_or_documentation(self):
        self.assertEqual(plan([])[1:], ([], 0))
        self.assertEqual(plan(["README.md", "docs/images/boot.png"])[1:], (["lint"], 0))

    def test_font_and_its_packaged_license(self):
        self.assertEqual(plan(["Fonts/SwiftBird.txt"])[1:], (["lint", "test-console-host", "test-terminal"], 8))
        self.assertEqual(plan(["Fonts/Terminus/OFL.txt"])[2], 33)

    def test_shared_and_unknown_always_select_full_matrix(self):
        for path in ["Makefile", "Kernel/Core/Memory/KernelHeap.swift", "FutureService/a.swift"]:
            _, targets, count = plan([path, "Domains/Storage/Storage.swift", "Fonts/SwiftBird.txt"])
            self.assertEqual(count, 88)
            self.assertEqual(set(targets), {"lint", "test", "test-uefi", "test-uefi-direct", "test-uefi-kernel"})

    def test_mixed_changes_do_not_repeat_guests_or_host_suites(self):
        keyboard = "Domains/Keyboard/Keyboard.swift"
        self.assertEqual(plan([keyboard, keyboard, "Fonts/SwiftBird.txt"])[2], 12)
        _, targets, count = plan([keyboard, "Tests/UEFI/product.py", "Domains/Terminal/Terminal.swift"])
        self.assertEqual(count, 17)
        self.assertFalse(planner["PRODUCT"] & set(targets))
        _, targets, count = plan(["Domains/Storage/Storage.swift", "Domains/Display/Display.swift"])
        self.assertEqual(count, 48)
        self.assertIn("test-host", targets)
        self.assertNotIn("test-console-host", targets)

    def test_storage_and_disk_cover_their_consumers(self):
        _, storage, count = plan(["Libraries/StoreFormat/Engine/StoreEngine.swift"])
        self.assertEqual(count, 28)
        self.assertTrue(set(planner["STORAGE"]) <= set(storage))
        self.assertEqual(plan(["Protocols/Block/BlockRequest.swift"])[2], 30)
        self.assertEqual(plan(["Libraries/StoreTrace/TraceGenerator.swift"])[2], 1)

    def test_firmware_and_application_changes(self):
        self.assertEqual(plan(["Loader/EFI/Entry.swift"])[2], 33)
        self.assertEqual(plan(["Programs/swift/version.swift"])[2], 18)
        self.assertEqual(plan(["Tests/UEFI/keyboard.py"])[2], 12)
        self.assertEqual(plan(["Tests/Boot/unfit-disk.py"])[2], 11)

    def test_console_imports_have_corresponding_checks(self):
        # A new consumer needs a decision about where its code runs.
        consumers = {"RasterText": set(), "KeyboardLayout": set(), "Screen": set()}
        for tree in ("Kernel", "Domains", "Libraries", "Protocols"):
            for path in (ROOT / tree).rglob("*.swift"):
                for module in re.findall(r"^\s*import (RasterText|KeyboardLayout|Screen)\b", path.read_text(), re.M):
                    name = path.relative_to(ROOT).as_posix()
                    consumers[module].add(name.split("/")[1] if tree == "Domains" else name)
        self.assertEqual(consumers["RasterText"], {"Terminal"})
        self.assertEqual(consumers["KeyboardLayout"], {"Keyboard"})
        self.assertEqual(consumers["Screen"], {
            "Terminal", "Display", "Compositor", "Painter", "Kernel/Core/Boot/BootSession.swift",
            "Kernel/Core/Boot/GraphicalOutput.swift", "Kernel/Core/Boot/DisplayDemonstration.swift",
            "Kernel/Core/Boot/DisplayLives.swift",
        })
        _, targets, _ = plan(["Protocols/Screen/Screen.swift"])
        self.assertTrue({"test-display", "test-display-refused", "test-short-replies",
                         "test-boot", "test-uefi-kernel"} <= set(targets))


class CheckoutTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith("GIT_") and k not in ("BASE", "MAKEFLAGS", "MAKEOVERRIDES", "MFLAGS")}
        self.git("init", "--quiet", "-b", "main")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "commit.gpgsign", "false")
        self.git("config", "core.hooksPath", "/dev/null")
        self.log = self.root / "invoked"
        (self.root / ".gitignore").write_text("invoked\nignored/\n")
        (self.root / "README.md").write_text("initial")
        (self.root / "Makefile").write_text("lint:\n\t@echo local-make >invoked\n")
        (self.root / "record.py").write_text(
            'import sys\nfrom pathlib import Path\nPath("invoked").write_text(" ".join(sys.argv[1:]))\n'
            'sys.exit(19 if Path("fail").exists() else 0)\n')
        self.git("config", "someos.testRunner", shlex.join([sys.executable, "record.py"]))
        self.git("add", ".")
        self.git("commit", "-qm", "base")
        self.git("switch", "-qc", "topic")

    def git(self, *args, check=True):
        return subprocess.run(["git", *args], cwd=self.root, env=self.env, check=check, capture_output=True)

    def invoke(self, *args):
        return subprocess.run([sys.executable, "-I", str(TOOL), *args], cwd=self.root, env=self.env,
                              capture_output=True, text=True, timeout=15)

    def test_rename_index_worktree_and_untracked(self):
        self.git("mv", "Makefile", "AGENTS.md")
        self.git("commit", "-qm", "rename")
        self.git("rm", "-q", "record.py")
        (self.root / "README.md").write_text("edited")
        (self.root / "line\nbreak").touch()
        (self.root / "ignored").mkdir()
        (self.root / "ignored/file").touch()
        self.assertEqual(planner["changes"]("main", self.root),
                         {"Makefile", "AGENTS.md", "record.py", "README.md", "line\nbreak"})

    def test_upstream_only_changes_do_not_count(self):
        self.git("switch", "-q", "main")
        (self.root / "README.md").write_text("upstream")
        self.git("commit", "-qam", "main only")
        self.git("switch", "-q", "topic")
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertFalse(self.log.exists())

    def test_staged_edit_reverted_only_in_worktree(self):
        file = self.root / "README.md"
        file.write_text("staged")
        self.git("add", "README.md")
        file.write_text("initial")
        self.assertEqual(planner["changes"]("main", self.root), {"README.md"})
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertEqual(self.log.read_text().strip(), "lint")

    def test_host_tests_use_configured_runner(self):
        source = self.root / "Tests/LibraryTests/RasterText/RasterTextTests.swift"
        source.parent.mkdir(parents=True)
        source.touch()
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertEqual(self.log.read_text(), "lint test-console-host")

    def test_invalid_runner_does_not_fall_back_to_make(self):
        (self.root / "README.md").write_text("edited")
        self.git("config", "someos.testRunner", "")
        self.assertNotEqual(self.invoke("--run").returncode, 0)
        self.assertFalse(self.log.exists())

    def test_unconfigured_checkout_uses_make(self):
        (self.root / "README.md").write_text("edited")
        self.git("config", "--unset", "someos.testRunner")
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertEqual(self.log.read_text().strip(), "local-make")

    def test_missing_base_stops_execution(self):
        (self.root / "unknown").touch()
        self.assertNotEqual(self.invoke("--base", "missing", "--run").returncode, 0)
        self.assertNotEqual(self.invoke("--base", "", "--run").returncode, 0)
        self.assertFalse(self.log.exists())

    def test_conflict_stops_execution(self):
        for branch in ("main", "topic"):
            self.git("switch", "-q", branch)
            (self.root / "README.md").write_text(branch)
            self.git("commit", "-qam", branch)
        self.assertEqual(self.git("merge", "main", check=False).returncode, 1)
        result = self.invoke("--run")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("index conflicts", result.stderr)
        self.assertFalse(self.log.exists())

    def test_only_selected_targets_reach_the_runner(self):
        (self.root / "Fonts").mkdir()
        (self.root / "Fonts/SwiftBird.txt").touch()
        self.assertEqual(self.invoke().returncode, 0)
        self.assertNotEqual(self.invoke("--run", "README.md").returncode, 0)
        self.assertFalse(self.log.exists())
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertEqual(self.log.read_text(), "lint test-console-host test-terminal")
        (self.root / "fail").touch()
        (self.root / "-n strange\nname").touch()
        self.assertEqual(self.invoke("--run").returncode, 19)
        self.assertEqual(self.log.read_text(), "lint test test-uefi-kernel test-uefi test-uefi-direct")


if __name__ == "__main__":
    unittest.main()
