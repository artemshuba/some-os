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
FULL_BOOTS = sum(planner["GUESTS"][name] for name in planner["FULL"])


class SelectionTests(unittest.TestCase):
    def test_session_profile(self):
        for path in ("Tests/UEFI/HeldStacks.swift", "Tests/UEFI/Session.swift", "Tests/UEFI/ShellChecks.swift",
                     "Tests/UEFI/ShellProgram+Session.swift", "Tests/UEFI/session.py"):
            self.assertEqual(plan([path])[1:], (["lint", "test-session"], 2))
        self.assertIn("test-session", plan(["Domains/Services/Terminal/Terminal.swift"])[1])

    def test_data_disk_runs_for_its_setup_and_the_shared_storage(self):
        self.assertEqual(plan(["Tests/UEFI/data-disk.py"])[1:], (["lint", "test-data-disk", "test-installed-programs"], 12))
        self.assertEqual(plan(["System/Startup/DataDisk.swift"])[1:],
                         (["lint", "test-hosted-seam", "test-data-disk", "test-installed-programs", "test-site-publication",
                           "test-site-publisher", "test-site-faults", "test-shared-disk"], 30))
        self.assertEqual(plan(["Tests/UEFI/shared-disk.py"])[1:], (["lint", "test-shared-disk"], 4))
        for name in ("InspectionRight", "StorageDomains", "StorageLives", "StoreRight", "SupervisedStoreRight"):
            self.assertTrue({"test-store", "test-storage-limits"} | planner["DATA_DISK"]
                            <= set(plan([f"System/Storage/{name}.swift"])[1]), name)

    def test_program_disk_boots_only_what_reads_it(self):
        for path in ("Tools/ProgramDisk/FileMedium.swift", "Tests/ToolTests/ProgramDisk/FileMediumTests.swift",
                     "Tests/ToolTests/check-program-disk.py", "Tests/Guest/Installed/Stamp/Stamp.swift"):
            self.assertEqual(plan([path])[1:], (["lint", "test-host", "test-program-disk", "test-installed-programs",
                                                 "test-shared-disk"], 10), path)
        self.assertEqual(plan(["Protocols/ProgramLibrary/ProgramManifest.swift"])[1:],
                         (["lint", "test-host", "test-fixture", "test-hosted-seam", "test-program-disk", "test-data-disk",
                           "test-installed-programs", "test-shared-disk"], 16))
        self.assertIn("test-program-disk", plan(["Libraries/StoreFormat/Engine/StoreEngine.swift"])[1])

    def test_installed_programs_run_for_their_domain_and_the_launch(self):
        self.assertEqual(plan(["Tests/UEFI/installed-programs.py"])[1:], (["lint", "test-installed-programs"], 6))
        for path in ("Domains/Services/Programs/ProgramShelf.swift", "System/Programs/InstalledPrograms.swift",
                     "System/Startup/DataDisk.swift", "Domains/Services/Storage/Storage.swift"):
            self.assertIn("test-installed-programs", plan([path])[1], path)
        self.assertIn("test-uefi-kernel", plan(["System/Sessions/InstalledLaunch.swift"])[1])

    def test_shell_modules(self):
        for path in ("Libraries/ShellSyntax/Command.swift", "Protocols/ShellSession/Messages.swift",
                     "Domains/Services/Shell/Shell.swift", "System/Sessions/ShellEndpoint.swift",
                     "System/Sessions/ShellRights.swift"):
            self.assertTrue({"test-console-host", "test-fixture", "test-hosted-seam", "test-uefi-kernel"}
                            <= set(plan([path])[1]), path)
        for folder in ("ShellSyntax", "ShellSession"):
            self.assertEqual(plan([f"Tests/LibraryTests/{folder}/Test.swift"])[1:], (["lint", "test-console-host"], 0))
        self.assertIn("test-session", plan(["Tests/Guest/Peers/ShellPeer.swift"])[1])

    def test_inventory(self):
        makefile = (ROOT / "Makefile").read_text()
        _, recipes = planner["split_recipes"](makefile.encode())
        self.assertEqual(set(recipes), planner["RECIPES"])
        rules = re.findall(r"^([a-z][a-z0-9-]*(?: [a-z0-9-]+)*):(?: |$)", makefile, re.M)
        available = {name for rule in rules for name in rule.split()}
        self.assertFalse(set(planner["GUESTS"]) - available)
        for targets in planner["RULES"].values():
            self.assertFalse(targets - available)

        steps = makefile.split("\ntest:\n")[1].split("\n\n")[0]
        direct = re.findall(r"--no-print-directory (test[\w-]+)", steps)
        self.assertEqual(len(direct), len(set(direct)))
        self.assertTrue({"test-boot", "test-memory", "test-store", "test-panic", "test-swift-apps"} <= set(direct))
        self.assertEqual(planner["DIRECT"] - {"test-console-host"}, set(direct) - {"test-kernels"})
        self.assertEqual(sum(planner["GUESTS"][goal] for goal in direct if goal != "test-kernels"),
                         planner["GUESTS"]["test"])
        self.assertEqual(sum(planner["STORAGE"].values()), 27)
        loader = (ROOT / "Loader/Makefile").read_text()
        children = re.search(r"^test-uefi-kernel: (.*)$", loader, re.M)[1].split()
        self.assertEqual(len(children), len(set(children)))
        self.assertEqual(set(children), planner["PRODUCT"])
        self.assertEqual(sum(planner["GUESTS"][goal] for goal in children), planner["GUESTS"]["test-uefi-kernel"])

    def test_wake_latency(self):
        for path in ("Tests/Guest/Boot/Timing/WakeLatency.swift", "Tests/Guest/Domains/WakeLoad/WakeLoad.swift",
                     "Tests/Boot/wake-latency.py", "Tests/Boot/wake-latency-test.py"):
            self.assertEqual(plan([path])[1:], (["lint", "test-wake-latency"], 4))
        self.assertIn("test", plan(["Kernel/Core/Concurrency/KernelClock.swift"])[1])

    def test_independent_registrations(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            for name, count in (("test-alpha", 2), ("test-beta", 3)):
                (folder / (name + ".txt")).write_text(str(count))
            guests = dict.fromkeys(planner["PRODUCT"], 0)
            guests["test-boot"] = 1
            planner["register_leaves"](guests, folder)
            self.assertEqual(guests["test"], 6)
            (folder / "test-boot.txt").write_text("1")
            with self.assertRaises(ValueError):
                planner["register_leaves"](dict.fromkeys(planner["PRODUCT"] | {"test-boot"}, 1), folder)

    def test_heap_retention(self):
        for path in ("Tests/Boot/heap-retention.py", "Tests/Guest/Boot/Memory/HeapRetention.swift"):
            self.assertEqual(plan([path])[1:], (["lint", "test-heap-retention"], 2))

    def test_no_changes_or_documentation(self):
        self.assertEqual(plan([])[1:], ([], 0))
        self.assertEqual(plan(["README.md", "docs/images/boot.png"])[1:], (["lint"], 0))

    def test_extent_fixtures_run_across_both_boot_paths(self):
        fixture = "Tests/UEFI/image-extent.py"
        self.assertEqual(plan([fixture])[1:], (["lint", "test-image-extent"], 11))
        self.assertEqual(plan([fixture, "Kernel/Arch/aarch64/Boot/kernel.ld"])[2], FULL_BOOTS + 11)

    def test_font_and_its_packaged_license(self):
        self.assertEqual(plan(["Fonts/SwiftBird.txt"])[1:], (["lint", "test-console-host", "test-terminal"], 8))
        self.assertEqual(plan(["Fonts/Terminus/OFL.txt"])[2], 67)

    def test_shared_and_unknown_always_select_full_matrix(self):
        for path in ["Makefile", "Kernel/Core/Memory/KernelHeap.swift", "FutureService/a.swift"]:
            _, targets, count = plan([path, "Domains/Services/Storage/Storage.swift", "Fonts/SwiftBird.txt"])
            self.assertEqual(count, FULL_BOOTS)
            self.assertEqual(set(targets), {"lint", "test", "test-uefi", "test-uefi-direct", "test-uefi-kernel"})

    def test_mixed_changes_do_not_repeat_guests_or_host_suites(self):
        keyboard = "Domains/Drivers/Keyboard/Keyboard.swift"
        self.assertEqual(plan([keyboard, keyboard, "Fonts/SwiftBird.txt"])[2], 24)
        _, targets, count = plan([keyboard, "Tests/UEFI/product.py", "Domains/Services/Terminal/Terminal.swift"])
        self.assertEqual(count, 61)
        self.assertFalse(planner["PRODUCT"] & set(targets))
        _, targets, count = plan(["Domains/Services/Storage/Storage.swift", "Domains/Drivers/Display/Display.swift"])
        self.assertEqual(count, 99)
        self.assertIn("test-host", targets)
        self.assertNotIn("test-console-host", targets)

    def test_aggregate_must_invoke_the_changed_rule(self):
        extra = {"test-console-host", "test-terminal", "test-keyboard", "test-session", "test-data-disk",
                 "test-installed-programs", "test-site", "test-site-publication", "test-site-publisher", "test-site-faults",
                 "test-shared-disk"}
        edits = {"test-store"} | extra
        _, targets, count = plan(["Makefile", "Kernel/Core/Memory/KernelHeap.swift"], edits)
        self.assertEqual(set(targets), planner["FULL"] | {"lint"} | extra)
        self.assertEqual(count, FULL_BOOTS + sum(planner["GUESTS"][name] for name in extra))

    def test_rule_lookalikes_are_not_recipes(self):
        body = b"test-store: $(KERNEL)\n\t@echo disk\n"
        for data in (b"define block\n" + body + b"endef\n", b"ifdef FLAG\n" + body + b"endif\n",
                     b"VALUE = \\\n" + body, b"test-unknown:\n\t@echo disk\n"):
            with self.subTest(data=data):
                _, commands = planner["split_recipes"](data)
                self.assertEqual(commands, {})

    def test_network_uses_both_device_orders_and_shared_transport_keeps_every_consumer(self):
        for path in ("Libraries/IPv4/IPv4Interface.swift", "Tests/LibraryTests/IPv4/EchoTests.swift",
                     "Libraries/TCP/Connection/Connection.swift", "Tests/LibraryTests/TCP/ClosingTests.swift",
                     "Libraries/Ethernet/EthernetFrame.swift", "Tests/Network/wire.py",
                     "Tests/Guest/Boot/Network/NetworkLife.swift", "Tests/Guest/Boot/Network/NetworkObservations.swift",
                     "Tests/Guest/Boot/Network/IPv4Demonstration.swift",
                     "Tests/Guest/Boot/Network/TransportDemonstration.swift", "Tests/Network/tcp.py",
                     "Domains/Drivers/NetworkDevice/Adapter.swift",
                     "Domains/Services/NetworkService/NetworkService.swift",
                     "Tests/Guest/Domains/NetworkProbe/NetworkProbe.swift", "Protocols/NetworkLink/LinkFrame.swift",
                     "Protocols/Transport/ByteStream.swift", "Tests/Guest/Domains/StreamEcho/StreamEcho.swift",
                     "Tests/Guest/Domains/StreamProbe/StreamProbe.swift"):
            _, targets, count = plan([path])
            self.assertEqual(count, 5)
            self.assertTrue({"test-net", "test-tcp", "test-site", "test-host", "test-hosted-seam"} <= set(targets))
        for path in ("Kernel/Core/Devices/VirtioPort.swift", "Kernel/Drivers/Virtio/VirtioTransport.swift"):
            self.assertEqual(set(plan([path])[1]), planner["FULL"] | {"lint"})

    def test_http_library_runs_its_host_tests_the_embedded_build_and_the_site(self):
        _, targets, count = plan(["Libraries/HTTP/RequestHeadParser.swift"])
        self.assertEqual((set(targets), count),
                         ({"lint", "test-host", "test-fixture", "test-hosted-seam", "test-site"}, 1))
        self.assertEqual(plan(["Tests/LibraryTests/HTTP/ResponseHeadTests.swift"])[1:], (["lint", "test-host"], 0))

    def test_the_format_of_a_publication_is_checked_on_both_sides(self):
        _, targets, count = plan(["Protocols/SiteFormat/PublicationParser.swift"])
        self.assertEqual((set(targets), count),
                         ({"lint", "test-host", "test-site-format", "test-fixture", "test-hosted-seam",
                           "test-site-publication", "test-site-publisher", "test-site-faults"}, 14))
        for path in ("Tools/site-format.py", "Tests/LibraryTests/SiteFormat/Fixtures/publication.txt"):
            self.assertEqual((set(plan([path])[1]), plan([path])[2]),
                             ({"lint", "test-host", "test-site-format", "test-site-publication",
                               "test-site-publisher", "test-site-faults"}, 14))
        for path in ("Tests/UEFI/site-publication.py", "Tests/UEFI/site-publications.py",
                     "Tests/LibraryTests/StoreFormat/SiteImageTests.swift"):
            self.assertEqual(plan([path])[1:], (["lint", "test-host", "test-site-publication", "test-site-publisher",
                                                 "test-site-faults", "test-shared-disk"], 18), path)

    def test_the_site_and_the_lives_of_the_network_keep_their_consumers(self):
        for path in ("Domains/Services/StaticSite/SiteSession.swift", "Site/index.html", "Tools/site-content.py"):
            self.assertEqual(set(plan([path])[1]),
                             {"lint", "test-fixture", "test-hosted-seam", "test-site", "test-site-format",
                              "test-site-publication", "test-site-publisher", "test-site-faults"}, path)
        self.assertEqual(plan(["Tests/UEFI/site.py"])[1:], (["lint", "test-site", "test-site-publication",
                                                             "test-site-publisher", "test-site-faults",
                                                             "test-shared-disk"], 19))
        self.assertEqual((set(plan(["Domains/Services/SitePublisher/SiteUpdate.swift"])[1])),
                         {"lint", "test-fixture", "test-hosted-seam", "test-site-publisher", "test-site-faults"})
        for path in ("Tools/publish-site.py", "Tests/Build/publish-site-test.py", "Tests/UEFI/site-publisher.py",
                     "Tests/UEFI/site-faults.py"):
            self.assertEqual(plan([path])[1:], (["lint", "test-site-format", "test-site-publisher", "test-site-faults",
                                                 "test-shared-disk"], 11), path)
        _, targets, count = plan(["System/Network/IPv4Life.swift"])
        self.assertEqual((set(targets), count),
                         ({"lint", "test-fixture", "test-hosted-seam", "test-net", "test-tcp", "test-site",
                           "test-site-publication", "test-site-publisher", "test-site-faults", "test-shared-disk"}, 23))

    def test_network_and_graphics_keep_all_direct_profiles(self):
        _, targets, count = plan(["Domains/Services/NetworkService/NetworkService.swift",
                                  "Libraries/SomeGraphics/Path.swift", "Tools/LayerViewer/Canvas.swift"])
        self.assertEqual(count, 22)
        for target in ("test-host", "test-hosted-seam", "test-net", "test-tcp", "test-graphics", "test-layers"):
            self.assertEqual(targets.count(target), 1)

    def test_storage_and_disk_cover_their_consumers(self):
        _, storage, count = plan(["Libraries/StoreFormat/Engine/StoreEngine.swift"])
        self.assertEqual(count, 58)
        self.assertTrue(set(planner["STORAGE"]) <= set(storage))
        self.assertEqual(plan(["Protocols/Block/BlockRequest.swift"])[2], 60)
        self.assertEqual(plan(["Libraries/StoreTrace/TraceGenerator.swift"])[2], 1)

    def test_firmware_and_application_changes(self):
        self.assertEqual(plan(["Loader/EFI/Entry.swift"])[2], 67)
        _, targets, count = plan(["Runtime/Swift/output.swift"])
        self.assertEqual(count, 53)
        self.assertIn("test-swift-apps", targets)
        self.assertEqual(plan(["Commands/Version/Version.swift"])[2], 53)
        self.assertEqual(plan(["Commands/Greet/Greet.swift"])[2], 53)
        self.assertEqual(plan(["Commands/Count/Count.swift"])[2], 53)
        # Only the Swift programs' kernel carries the Swift test programs.
        self.assertEqual(plan(["Tests/Guest/Programs/Runtime/printer.swift"])[1:], (["lint", "test-swift-apps"], 1))
        # The bundle's check runs in every profile's boot, as shared code.
        self.assertTrue(planner["FULL"] <= set(plan(["Tests/Programs/check-bundle.py"])[1]))
        self.assertTrue(planner["FULL"] <= set(plan(["Tests/Build/check-core-inputs.py"])[1]))
        # The assembly and C test programs and their runtimes are shared code, the ABI program loading.
        self.assertTrue(planner["FULL"] <= set(plan(["Tests/Guest/Programs/Isolation/sandbox.S"])[1]))
        self.assertTrue(planner["FULL"] <= set(plan(["Runtime/Picolibc/system.c"])[1]))
        self.assertEqual(plan(["Tests/Programs/swift-output-test.c"])[1:], (["lint", "test-swift-apps"], 1))
        self.assertEqual(plan(["Tests/Programs/swift-input-test.c"])[1:], (["lint", "test-swift-apps"], 1))
        self.assertEqual(plan(["Tests/Guest/Boot/InputDemonstration.swift"])[1:], (["lint", "test-swift-apps"], 1))
        self.assertEqual(plan(["Tests/Guest/Boot/PipeDemonstration.swift"])[1:], (["lint", "test-swift-apps"], 1))
        self.assertEqual(
            plan(["Tests/Guest/Boot/StagedImageDemonstration.swift"])[1:], (["lint", "test-swift-apps"], 1))
        self.assertEqual(plan(["Tests/UEFI/keyboard.py"])[2], 24)
        self.assertEqual(plan(["Tests/Boot/unfit-disk.py"])[2], 11)

    def test_graphics_uses_shared_glyphs_and_display_but_has_its_own_profile(self):
        for path in ["Tests/Guest/Domains/GraphicsDemo/Specimen.swift", "Libraries/SomeGraphics/Path.swift",
                     "Tests/Guest/Boot/Graphics/GraphicsBoot.swift"]:
            _, targets, count = plan([path])
            self.assertEqual(count, 17)
            self.assertTrue({"test-host", "test-hosted-seam", "test-desktop", "test-graphics", "test-layers"} <= set(targets))
        for path in ["Tools/console-font.py", "Fonts/Terminus/ter-u16n.bdf.gz", "Fonts/Terminus/ter-u32n.bdf.gz"]:
            self.assertEqual(plan([path])[2], 20)
        for path in ["Tests/Boot/check-desktop.py", "Tools/run-desktop.py", "Tools/DesktopWindow.swift"]:
            self.assertEqual(plan([path])[1:], (["lint", "test-desktop"], 7))
        self.assertEqual(set(plan(["Tests/Boot/check-pointer.py"])[1]), {"lint", "test-pointer", "test-desktop"})
        self.assertEqual(plan(["Tests/Boot/check-graphics.py"])[2], 5)
        self.assertEqual(plan(["Tests/Boot/check-display.py"])[2], 15)
        self.assertIn("test-desktop", plan(["Tests/UEFI/product.py"])[1])
        for path in ["Tools/LayerViewer/Canvas.swift", "Tests/Guest/Boot/Graphics/FrameTimer.swift",
                     "Tests/Boot/motion-metrics.py", "Tests/Boot/check-layers.py"]:
            self.assertEqual(plan([path])[2], 2)
        self.assertNotIn("test-graphics", plan(["Tests/Guest/Domains/Painter/Painter.swift"])[1])

    def test_console_imports_have_corresponding_checks(self):
        # A new consumer needs a decision about where its code runs.
        consumers = {"RasterText": set(), "KeyboardLayout": set(), "Screen": set()}
        # A domain counts by its name, the folder its sources are in.
        domain_trees = ("Domains/Drivers", "Domains/Services", "Tests/Guest/Domains")
        for tree in ("Kernel", "System", "Tests/Guest/Boot", "Tests/UEFI", "Libraries", "Protocols", *domain_trees):
            for path in (ROOT / tree).rglob("*.swift"):
                for module in re.findall(r"^\s*import (RasterText|KeyboardLayout|Screen)\b", path.read_text(), re.M):
                    name = path.relative_to(ROOT).as_posix()
                    consumers[module].add(path.relative_to(ROOT / tree).parts[0] if tree in domain_trees else name)
        self.assertEqual(consumers["RasterText"], {"Terminal"})
        self.assertEqual(consumers["KeyboardLayout"], {"Keyboard"})
        self.assertEqual(consumers["Screen"], {
            "Keyboard", "Tests/Guest/Boot/Graphics/InputLives.swift",
            "Tests/Guest/Boot/Graphics/DesktopBoot.swift", "Tests/Guest/Boot/Graphics/DesktopHost.swift",
            "Terminal", "Display", "Compositor", "Painter", "System/Sessions/BootSession.swift",
            "System/Startup/GraphicalOutput.swift", "Tests/Guest/Boot/DisplayDemonstration.swift",
            "System/Startup/DisplayLives.swift", "GraphicsDemo", "Tests/Guest/Boot/Graphics/GraphicsBoot.swift",
            "Tests/Guest/Boot/Graphics/LayerBoot.swift", "Tests/UEFI/Session.swift",
        })
        _, targets, _ = plan(["Protocols/Screen/Screen.swift"])
        self.assertTrue({"test-graphics", "test-layers", "test-display", "test-display-refused", "test-short-replies",
                         "test-boot", "test-uefi-kernel"} <= set(targets))


class TemporaryCheckout(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith("GIT_") and k not in ("PHASE", "BASE", "MAKEFLAGS", "MAKEOVERRIDES", "MFLAGS")}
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


class CheckoutTests(TemporaryCheckout):
    def test_rename_index_worktree_and_untracked(self):
        self.git("mv", "Makefile", "AGENTS.md")
        self.git("commit", "-qm", "rename")
        self.git("rm", "-q", "record.py")
        (self.root / "README.md").write_text("edited")
        (self.root / "line\nbreak").touch()
        (self.root / "ignored").mkdir()
        (self.root / "ignored/file").touch()
        self.assertEqual(planner["changes"]("main", self.root),
                         ({"Makefile", "AGENTS.md", "record.py", "README.md", "line\nbreak"}, set()))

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
        self.assertEqual(planner["changes"]("main", self.root), ({"README.md"}, set()))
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


class PolicyTests(TemporaryCheckout):
    def make_case(self, name, subject):
        directory = self.root / "Tests/Breakages"
        directory.mkdir(parents=True, exist_ok=True)
        (directory / (name + ".txt")).write_text(f"file: {subject}\n--- old\n")

    def test_development_keeps_consumers_and_samples_shared_code(self):
        (self.root / "shared").touch()
        (self.root / "Fonts").mkdir()
        (self.root / "Fonts/SwiftBird.txt").touch()
        result = self.invoke("--phase", "dev", "--run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(set(self.log.read_text().split()), {"test-host", "test-terminal", "test-boot"})
        self.assertIn("Expected QEMU boots: 9", result.stdout)
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertEqual(self.log.read_text(), "lint test test-uefi-kernel test-uefi test-uefi-direct")

    def test_merge_selects_changed_cases_and_their_subjects(self):
        self.make_case("affected", "Fonts/SwiftBird.txt")
        self.make_case("unrelated", "other.swift")
        self.git("add", "Tests")
        self.git("commit", "-qm", "cases")
        self.git("branch", "-f", "main")
        self.make_case("new-case", "other.swift")
        (self.root / "Fonts").mkdir()
        (self.root / "Fonts/SwiftBird.txt").touch()
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertEqual(self.log.read_text(),
                         "lint test-console-host test-harness test-terminal test-breakages ONLY=affected new-case")
        self.assertEqual(self.invoke("--phase", "dev", "--run").returncode, 0)
        self.assertEqual(self.log.read_text(), "test-console-host test-harness test-terminal")

    def test_deleted_case_does_not_run_all_breakages(self):
        self.make_case("removed", "other.swift")
        self.git("add", "Tests")
        self.git("commit", "-qm", "cases")
        self.git("branch", "-f", "main")
        self.git("rm", "Tests/Breakages/removed.txt")
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertEqual(self.log.read_text(), "lint test-harness")

    def test_unusable_case_name_stops_dispatch(self):
        self.make_case("bad name", "other.swift")
        self.assertNotEqual(self.invoke("--run").returncode, 0)
        self.assertFalse(self.log.exists())

    def test_planner_changes_do_not_boot_the_kernel(self):
        tools = self.root / "Tools"
        tools.mkdir()
        (tools / "test-plan.py").touch()
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertEqual(self.log.read_text(), "lint test-harness")
        self.assertEqual(self.invoke("--phase", "dev", "--run").returncode, 0)
        self.assertEqual(self.log.read_text(), "test-selection")

    def test_package_and_loader_are_outside_the_scratch_kernel_build(self):
        (self.root / "Package.swift").touch()
        self.assertEqual(self.invoke("--phase", "dev", "--run").returncode, 0)
        self.assertEqual(self.log.read_text(), "test-host")
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertEqual(self.log.read_text(), "lint test-host")
        (self.root / "Loader").mkdir()
        (self.root / "Loader/Makefile").touch()
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertEqual(self.log.read_text(), "lint test-host test-uefi-kernel test-uefi test-uefi-direct")

    def test_build_scripts_select_scratch_build_once(self):
        (self.root / "Tools").mkdir()
        (self.root / "Tools/build-step.sh").touch()
        (self.root / "Tests/Build").mkdir(parents=True)
        (self.root / "Tests/Build/build-system-test.sh").touch()
        self.assertEqual(self.invoke("--run").returncode, 0)
        self.assertEqual(self.log.read_text().split().count("test-build-system"), 1)


class DaytimeTests(unittest.TestCase):
    def setUp(self):
        self.policy = runpy.run_path(str(ROOT / "Tools/test-policy.py"))
        self.inv = dict(planner)
        # A feature branch can extend the inventory before its targets exist on main.
        self.inv["GUESTS"] = {**planner["GUESTS"], "test-net": 2, "test-swift-apps": 1, "test-layers": 1}
        self.inv["RULES"] = {**planner["RULES"], "Network link": {"test-host", "test-net"},
                             "Apps": {"test-swift-apps"}, "Layers": {"test-layers"}}

        def branch(paths, recipes, covered=frozenset()):
            extra = {"Domains/Services/Network/Net.swift": "Network link", "Tests/Programs/app.py": "Apps",
                     "Tools/LayerViewer/view.swift": "Layers"}
            areas, targets, count = plan(set(paths) - extra.keys(), recipes, covered)
            for path in extra.keys() & set(paths):
                areas[extra[path]].append(path)
            return areas, targets, count
        self.inv["plan"] = branch
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = tmp.name

    def choose(self, paths, phase="merge", evidence=None):
        return self.policy["select"](self.inv, paths, set(), phase, self.root, evidence)[1:]

    def test_program_loading_boots_the_refusal_of_an_absent_program(self):
        targets, _ = self.choose({"Kernel/Arch/aarch64/Box/BundledProgram.swift"})
        self.assertTrue({"test-boot", "test-swift-apps", "test-console-writers"} <= set(targets))

    def test_box_launch_boots_both_stack_limits(self):
        for name in ("HardwareDomain", "HardwareDomain+Bundle", "ProgramImage", "StagedImage"):
            targets, _ = self.choose({f"Kernel/Core/Domains/{name}.swift"})
            self.assertTrue({"test-stack-starvation", "test-swift-apps"} <= set(targets), name)
            self.assertNotIn("test", targets, name)
        self.assertEqual(self.inv["GUESTS"]["test-stack-starvation"], 2)

    def test_the_bitmap_check_runs_with_the_build_checks(self):
        targets, _ = self.choose({"Tests/Build/bitmap-inputs.sh"})
        self.assertIn("test-build-system", targets)

    def test_system_profiles_cover_their_own_consumers(self):
        for path in ("System/Profiles/Interactive.swift", "System/Startup/GraphicalOutput.swift",
                     "System/Sessions/BootSession.swift", "System/Sessions/ShellHost.swift", "System/Sessions/ShellEndpoint.swift",
                     "System/Sessions/ForegroundProgram.swift", "System/Sessions/ProgramGroup.swift"):
            targets, _ = self.choose([path])
            self.assertTrue({"test-boot", "test-uefi-kernel"} <= set(targets), path)
            self.assertNotIn("test", targets, path)
        self.assertEqual(set(self.choose(["Domains/Services/Shell/Shell.swift"], "dev")[0]),
                         {"test-console-host", "test-session"})
        self.assertIn("test-keyboard", self.choose(["System/Sessions/KeyboardInput.swift"])[0])
        shared = self.choose(["System/Startup/DisplayLives.swift"])[0]
        self.assertTrue({"test-display", "test-layers", "test-uefi-kernel"} <= set(shared))
        direct = ["System/Profiles/Direct.swift"]
        self.assertEqual(self.choose(direct)[0], ["lint", "test"])
        self.assertEqual(self.choose(direct, "dev")[0], ["test-boot", "test-net"])
        self.assertEqual(self.choose(direct, "integration"), (["test-boot"], 1))
        self.assertTrue(planner["FULL"] <= set(self.choose(["System/Startup/Unknown.swift"])[0]))

    def test_device_consumers_and_core_escalation(self):
        paths = {"Kernel/Drivers/Virtio/SplitQueue.swift", "Domains/Services/Network/Net.swift"}
        self.assertEqual(self.choose(paths, "dev")[1], 2)
        targets, count = self.choose(paths)
        self.assertTrue({"test-net", "test-disk-departures", "test-keyboard", "test-display",
                         "test-boot", "test-short-replies"} <= set(targets))
        self.assertNotIn("test", targets)
        self.assertLess(count, 15)
        for path in ("Kernel/Core/Memory/KernelHeap.swift", "Kernel/Core/Threads/Scheduler.swift",
                     "Kernel/Arch/aarch64/Exceptions/vectors.S", "Kernel/Support/Cores/SpinLock.swift",
                     "Unknown/New.swift"):
            self.assertTrue(planner["FULL"] <= set(self.choose(paths | {path})[0]), path)

    def test_application_heap_spares_the_kernels_suites(self):
        targets, count = self.choose(["Kernel/Support/Box/BoxHeap.swift"])
        self.assertTrue({"test-host", "test-swift-apps", "test-boot", "lint"} <= set(targets))
        self.assertLess(count, 5)
        self.assertEqual(self.choose(["Kernel/Support/Box/BoxHeapRefusal.swift"], "dev")[0],
                         ["test-host", "test-swift-apps"])
        # The blocks are shared, so a change to them is a change to the kernel's memory.
        self.assertTrue(planner["FULL"] <= set(self.choose(["Kernel/Support/Memory/BlockHeap.swift"])[0]))

    def test_application_identity_spares_the_kernels_suites(self):
        targets, count = self.choose(["Kernel/Support/Identity/VersionNumber.swift"])
        self.assertTrue({"test-host", "test-swift-apps", "test-boot", "lint"} <= set(targets))
        self.assertLess(count, 5)
        self.assertEqual(self.choose(["Kernel/Support/Identity/VersionPart.swift"], "dev")[0],
                         ["test-host", "test-swift-apps"])
        # Only Swift sources there: anything else is unknown and keeps full coverage.
        self.assertTrue(planner["FULL"] <= set(self.choose(["Kernel/Support/Identity/notes.txt"])[0]))

    def test_application_heap_registration_is_not_a_shared_build_edit(self):
        old = b"PROGRAM_OBJECTS := $(SWIFT_RUNTIME_OBJECTS) $(LIBC)\nFLAGS := stable\n"
        new = (b"SWIFT_HEAP_SOURCES := Runtime/Swift/heap.swift\nSWIFT_HEAP_OBJECT := heap.o\n"
               b"PROGRAM_OBJECTS := $(SWIFT_RUNTIME_OBJECTS) $(SWIFT_HEAP_OBJECT) $(LIBC)\nFLAGS := stable\n"
               b"$(SWIFT_HEAP_OBJECT): $(SWIFT_HEAP_SOURCES)\n\t@compile\n")
        paths = {"Makefile", "Tests/Programs/app.py"}
        self.assertEqual(self.choose(paths, evidence={"Makefile": [old, old, new, new]})[1], 1)
        changed = new.replace(b"stable", b"changed")
        targets, _ = self.choose(paths, evidence={"Makefile": [old, old, changed, changed]})
        self.assertTrue(planner["FULL"] <= set(targets))

    def test_integration_only_checks_guest_changes(self):
        self.assertEqual(self.choose(["README.md", "Tools/test-policy.py"], "integration"), ([], 0))
        self.assertEqual(self.choose(["Commands/Version/Version.swift"], "integration"), (["test-boot"], 1))
        self.assertEqual(self.choose(["Tests/Guest/Programs/Memory/grower.c"], "integration"), (["test-boot"], 1))
        self.assertEqual(self.choose([], "integration"), ([], 0))

    def test_feature_registration_preserves_shared_build_edits(self):
        old = b"FLAGS := stable\ntest:\n\t@$(MAKE) --no-print-directory test-boot\n"
        new = old + b"\t@$(MAKE) --no-print-directory test-layers\ntest-layers:\n\t@echo layers\n"
        paths = {"Makefile", "Tools/LayerViewer/view.swift"}
        evidence = {"Makefile": [old, old, new, new]}
        self.assertEqual(self.choose(paths, evidence=evidence)[1], 1)
        folder = Path(self.root) / "Tests/Breakages"
        folder.mkdir(parents=True)
        (folder / "legacy.txt").write_text("file: Makefile\n--- old\n")
        (folder / "added.txt").write_text("file: Tools/LayerViewer/view.swift\n--- old\n")
        paths.add("Tests/Breakages/added.txt")
        self.assertEqual(self.choose(paths, evidence=evidence)[0][-1], "ONLY=added")
        evidence["Makefile"][2] = new.replace(b"stable", b"changed")
        targets, _ = self.choose(paths, evidence=evidence)
        self.assertTrue(planner["FULL"] <= set(targets))
        self.assertIn("test-build-system", targets)
        self.assertEqual(targets[-1], "ONLY=added legacy")
        self.assertTrue(planner["FULL"] <= set(self.choose(paths)[0]))

    def test_swift_program_declaration_is_a_registration(self):
        old = b"$(call program,15,flooder,c,Tests/Guest/Programs/Scheduling/flooder.c,direct,)\nFLAGS := stable\n"
        new = old + b"$(call program,16,greeter,swift,Commands/Greeter/Greeter.swift,swift-apps,)\n"
        paths = {"Makefile", "Commands/Greeter/Greeter.swift", "Tests/Programs/app.py"}
        evidence = {"Makefile": [old, old, new, new]}
        self.assertFalse(planner["FULL"] <= set(self.choose(paths, evidence=evidence)[0]))
        # Only the added Swift program's declaration is a registration, not another program's.
        evidence["Makefile"][2:] = [new.replace(b"flooder,c", b"flooder,asm")] * 2
        self.assertTrue(planner["FULL"] <= set(self.choose(paths, evidence=evidence)[0]))

    def test_selftest_profile_list_is_a_registration(self):
        old = (b"SELFTEST_KERNELS := panic hang\nSELFTEST_KERNELS_EMPTY := hang\n"
               b"SELFTEST_KERNELS_DIRECT := panic\nFLAGS := stable\n")
        new = (b"SELFTEST_KERNELS := panic hang net\nSELFTEST_KERNEL_DEFINES_net := -DSELFTEST_NET\n"
               b"SELFTEST_KERNELS_EMPTY := hang net\nSELFTEST_KERNELS_DIRECT := panic\nFLAGS := stable\n")
        paths = {"Makefile", "Domains/Services/Network/Net.swift"}
        evidence = {"Makefile": [old, old, new, new]}
        # The network test's two boots and the ordinary boot for the domain's change.
        targets, count = self.choose(paths, evidence=evidence)
        self.assertEqual((set(targets), count), ({"test-host", "test-boot", "test-net", "lint"}, 3))
        # A kernel moved between profiles changes what another kernel carries.
        evidence["Makefile"][2:] = [new.replace(b"EMPTY := hang net", b"EMPTY := net")
                                    .replace(b"DIRECT := panic", b"DIRECT := panic hang")] * 2
        self.assertTrue(planner["FULL"] <= set(self.choose(paths, evidence=evidence)[0]))

    def test_domain_registration_is_a_registration_in_its_group(self):
        old = b"SERVICE_DOMAINS := Storage Terminal\nDRIVER_DOMAINS := Clock\nFLAGS := stable\n"
        new = b"SERVICE_DOMAINS := Storage Terminal Network\nDRIVER_DOMAINS := Clock\nFLAGS := stable\n"
        paths = {"Makefile", "Domains/Services/Network/Net.swift"}
        evidence = {"Makefile": [old, old, new, new]}
        self.assertFalse(planner["FULL"] <= set(self.choose(paths, evidence=evidence)[0]))
        # A service registered as a driver is a shared edit: the driver list's readers change.
        evidence["Makefile"][2:] = [old.replace(b"Clock\n", b"Clock Network\n")] * 2
        self.assertTrue(planner["FULL"] <= set(self.choose(paths, evidence=evidence)[0]))

    def test_direct_boot_arm_is_a_registration_only_with_its_snapshots(self):
        direct = self.policy["ENTRIES"][1]
        old = b"            #else\n                endBoot(writingTo: machine.console)\n"
        new = (b"            #elseif SELFTEST_SWIFT_APPS\n"
               b"                ApplicationsDemonstration.run(writingTo: &machine.console)\n"
               b"                endBoot(writingTo: machine.console)\n") + old
        paths = {direct, "Tests/Programs/app.py"}
        self.assertEqual(self.choose(paths, evidence={direct: [old, old, new, new]})[1], 2)
        # Callers that supply only the entry's and the Makefile's snapshots keep broad coverage.
        self.assertTrue(planner["FULL"] <= set(self.choose(paths)[0]))
        self.assertTrue(planner["FULL"] <= set(self.choose(paths, evidence={direct: [old, new, new]})[0]))

    def test_dispatch_does_not_hide_scheduler_edits(self):
        entry = self.policy["ENTRY"]
        old = b"    Scheduler.start()\n"
        new = old + (b"    #elseif SELFTEST_SWIFT_APPS\n        ApplicationsDemonstration.run(writingTo: &machine.console)\n"
                     b"        endBoot(writingTo: machine.console)\n")
        paths = {entry, "Tests/Programs/app.py"}
        evidence = {entry: [old, old, new, new]}
        self.assertEqual(self.choose(paths, evidence=evidence)[1], 2)
        evidence[entry][1] = old.replace(b"start", b"stop")
        self.assertTrue(planner["FULL"] <= set(self.choose(paths, evidence=evidence)[0]))


class RecipeTests(TemporaryCheckout):
    FULL_PLAN = "test test-uefi-kernel test-uefi test-uefi-direct test-build-system"

    def setUp(self):
        super().setUp()
        self.file = self.root / "Makefile"
        self.original = (ROOT / "Makefile").read_text()
        self.file.write_text(self.original)
        (self.root / "mk").mkdir()
        for rules in sorted((ROOT / "mk").glob("*.mk")):
            (self.root / "mk" / rules.name).write_text(rules.read_text())
        self.programs = self.root / "mk/programs.mk"
        self.program_rules = self.programs.read_text()
        self.git("add", ".")
        self.git("commit", "-qm", "test rules")
        self.git("branch", "-f", "main")

    def move_host_recipe_to_an_include(self):
        """Commit a base whose test-host recipe lives in a new included file."""
        recipe = re.search(r"(?m)^test-host: check-tools\n(?:\t.*\n)+", self.original)[0]
        include = "include $(MAKEFILE_DIR)/mk/programs.mk\n"
        root = self.original.replace(recipe, "").replace(include, include + "include $(MAKEFILE_DIR)/mk/host.mk\n")
        (self.root / "mk/host.mk").write_text(recipe)
        self.file.write_text(root)
        self.git("add", ".")
        self.git("commit", "-qm", "included recipe")
        self.git("branch", "-f", "main")
        return recipe

    def check_plan(self, targets, boots):
        result = self.invoke("--run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"Expected QEMU boots: {boots}\n", result.stdout)
        self.assertEqual(self.log.read_text(), "lint " + targets)

    def test_store_commands_only(self):
        self.file.write_text(self.original.replace("$(store-line-arguments) $(KERNEL) $(STORE_TEST_DIR)/second",
                                                   "$(store-line-arguments) $(KERNEL) $(STORE_TEST_DIR)/retry"))
        self.check_plan("test-store", 3)

    def test_boot_recipe_includes_four_core_caller(self):
        self.file.write_text(self.original.replace("test-boot: $(KERNEL)\n", "test-boot: $(KERNEL)\n\t@echo boot\n"))
        self.check_plan("test-boot test-boot-smp4", 2)

    def test_committed_staged_and_reverted_commands(self):
        host = self.original.replace("test-host: check-tools\n", "test-host: check-tools\n\t@echo host\n")
        self.file.write_text(host)
        self.git("commit", "-qam", "host")
        self.check_plan("test-host", 0)
        self.file.write_text(host.replace("test-uefi:\n", "test-uefi:\n\t@echo loader\n"))
        self.git("add", "Makefile")
        self.file.write_text(host.replace("test-terminal: efi-kernel\n", "test-terminal: efi-kernel\n\t@echo console\n"))
        (self.root / "Fonts").mkdir()
        (self.root / "Fonts/SwiftBird.txt").touch()
        self.check_plan("test-host test-terminal test-uefi", 23)

    def test_reverted_shared_setting_requires_full_coverage(self):
        self.file.write_text("FLAGS := changed\n" + self.original)
        self.git("add", "Makefile")
        self.file.write_text(self.original.replace("test-uefi:\n", "test-uefi:\n\t@echo loader\n"))
        self.check_plan("test test-uefi-kernel test-uefi test-uefi-direct test-build-system", FULL_BOOTS)

    def test_included_recipe_alone(self):
        recipe = self.move_host_recipe_to_an_include()
        (self.root / "mk/host.mk").write_text(recipe + "\t@echo host\n")
        self.check_plan("test-host", 0)

    def test_included_and_root_recipes_together(self):
        recipe = self.move_host_recipe_to_an_include()
        (self.root / "mk/host.mk").write_text(recipe + "\t@echo host\n")
        self.file.write_text(self.file.read_text().replace("test-uefi:\n", "test-uefi:\n\t@echo loader\n"))
        self.check_plan("test-host test-uefi", 15)

    def test_shared_setting_in_an_include_requires_full_coverage(self):
        self.programs.write_text(self.program_rules + "FLAGS := changed\n")
        self.check_plan(self.FULL_PLAN, FULL_BOOTS)

    def test_shared_setting_in_an_include_beside_a_root_recipe(self):
        self.programs.write_text(self.program_rules.replace("PROGRAM_C_FLAGS := ", "PROGRAM_C_FLAGS := -DCHANGED "))
        self.file.write_text(self.original.replace("test-uefi:\n", "test-uefi:\n\t@echo loader\n"))
        self.check_plan(self.FULL_PLAN, FULL_BOOTS)

    def test_staged_include_setting_reverted_in_the_worktree(self):
        self.programs.write_text(self.program_rules + "FLAGS := changed\n")
        self.git("add", "mk/programs.mk")
        self.programs.write_text(self.program_rules)
        self.file.write_text(self.original.replace("test-uefi:\n", "test-uefi:\n\t@echo loader\n"))
        self.check_plan(self.FULL_PLAN, FULL_BOOTS)

    def test_added_or_removed_include_requires_full_coverage(self):
        include = "include $(MAKEFILE_DIR)/mk/programs.mk\n"
        (self.root / "mk/extra.mk").write_text("EXTRA := value\n")
        self.file.write_text(self.original.replace(include, include + "include $(MAKEFILE_DIR)/mk/extra.mk\n"))
        self.check_plan(self.FULL_PLAN, FULL_BOOTS)
        (self.root / "mk/extra.mk").unlink()
        self.file.write_text(self.original.replace(include, ""))
        self.check_plan(self.FULL_PLAN, FULL_BOOTS)

    def test_unusual_or_missing_includes_keep_full_coverage(self):
        include = "include $(MAKEFILE_DIR)/mk/programs.mk\n"
        for edit in ("-include $(MAKEFILE_DIR)/mk/programs.mk\n", "include mk/programs.mk\n",
                     include + include):
            with self.subTest(edit=edit):
                self.file.write_text(self.original.replace(include, edit).replace(
                    "test-uefi:\n", "test-uefi:\n\t@echo loader\n"))
                self.check_plan(self.FULL_PLAN, FULL_BOOTS)
        self.file.write_text(self.original.replace("test-uefi:\n", "test-uefi:\n\t@echo loader\n"))
        self.programs.unlink()
        self.check_plan(self.FULL_PLAN, FULL_BOOTS)

    def test_partial_evidence_never_narrows_an_include(self):
        """A caller with only the root Makefile's snapshots cannot see an included recipe."""
        recipe = self.move_host_recipe_to_an_include()
        (self.root / "mk/host.mk").write_text(recipe + "\t@echo host\n")
        paths, recipes = planner["changes"]("main", self.root)
        self.assertEqual((paths, recipes), ({"mk/host.mk"}, set()))
        self.assertEqual(set(plan(paths, recipes)[1]), planner["FULL"] | {"lint"})
        policy = runpy.run_path(str(ROOT / "Tools/test-policy.py"))
        targets = policy["select"](planner, paths, recipes, "merge", str(self.root), {})[1]
        self.assertTrue(planner["FULL"] | {"test-build-system"} <= set(targets))

    def test_ambiguous_edits_keep_full_coverage(self):
        for edit in ["test-store: new-dependency\n", "test-store: $(KERNEL)\n\t@echo disk\nGLOBAL := x\n",
                     "test-store: $(KERNEL)\n\t@echo one\n\ntest-store: $(KERNEL)\n",
                     "test-store: $(KERNEL)\n\t@echo one\\\nnext\n", "test-store: $(KERNEL)\n\t@echo \0\n"]:
            with self.subTest(edit=edit):
                self.file.write_text(self.original.replace("test-store: $(KERNEL)\n", edit))
                self.check_plan("test test-uefi-kernel test-uefi test-uefi-direct test-build-system", FULL_BOOTS)
        self.file.unlink()
        self.check_plan("test test-uefi-kernel test-uefi test-uefi-direct test-build-system", FULL_BOOTS)


if __name__ == "__main__":
    unittest.main()
