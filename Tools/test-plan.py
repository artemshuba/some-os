"""Select development checks from a local Git checkout. Explicit paths only preview a plan."""
import argparse
from functools import partial
import os
from pathlib import Path
import re
import runpy
import shlex
import stat
import subprocess
import sys
from collections import defaultdict

# Default guest counts. An aggregate replaces all of its children in the plan.
STORAGE = {
    "test-store": 3, "test-large-disk": 2, "test-unfit-disks": 11,
    "test-storage-faults": 1, "test-storage-limits": 1, "test-storage-space": 1,
    "test-storage-pieces": 5, "test-large-values": 1, "test-storage-recovery": 1,
    "test-storage-replay": 1,
}
GUESTS = {
    "lint": 0, "test-console-host": 0, "test-host": 0, "test-store-images": 0,
    "test-harness": 0, "test-fixture": 0, "test-hosted-seam": 0, "test-boot": 1,
    "test-display": 1, "test-display-refused": 1, "test-disk-departures": 1, "test-short-replies": 1,
    **STORAGE,
    "test-boot-smp4": 1, "test-boot-max": 1, "test-panic": 1, "test-hang": 1, "test-trap": 1,
    "test-fault": 1, "test-fault-null": 1, "test-fault-write": 1, "test-fault-execute": 1,
    "test-fault-overflow": 1, "test-core-fault": 1, "test-thread-overflow": 1, "test-domain-kernel-trap": 1,
    "test-stack-starvation": 2, "test-console-writers": 1, "test-domain-stops": 1, "test-task-switch": 1,
    "test-memory": 1, "test-second-owner": 1, "test-other-controller": 1, "test-early-allocation": 1,
    "test-interrupt-allocation": 1, "test-exception-migration": 1,
    "test-boot-stub-exclusives": 0, "test-exception-paths": 0,
    "test-keyboard": 4, "test-terminal": 8, "test-uefi-memory": 6, "test-session": 2, "test-data-disk": 6,
    "test-installed-programs": 6, "test-site": 1, "test-site-publication": 7, "test-site-publisher": 4, "test-site-faults": 3,
    "test-shared-disk": 4, "test-uefi": 15, "test-uefi-direct": 1,
}
PRODUCT = {"test-terminal", "test-keyboard", "test-uefi-memory", "test-session", "test-data-disk",
           "test-installed-programs", "test-site", "test-site-publication", "test-site-publisher", "test-site-faults",
           "test-shared-disk"}
FIRMWARE = {"test-uefi-kernel", "test-uefi", "test-uefi-direct"}
FULL = {"test"} | FIRMWARE


def register_leaves(guests, folder):
    """Each additional direct test owns its count. The Makefile is checked independently."""
    for path in sorted(folder.glob("*.txt")):
        value = path.read_text().strip()
        if (path.stem in guests or path.stem in FULL or not re.fullmatch(r"test-[a-z0-9-]+", path.stem)
                or not re.fullmatch(r"0|[1-9][0-9]*", value)):
            raise ValueError(f"duplicate or invalid guest count in {path}")
        guests[path.stem] = int(value)
    direct = set(guests) - FULL - PRODUCT - {"lint"}
    guests["test"] = sum(guests[t] for t in direct)
    guests["test-uefi-kernel"] = sum(guests[t] for t in PRODUCT)
    return direct


DIRECT = register_leaves(GUESTS, Path(__file__).resolve().parents[1] / "Tests/Build/guests")
# Preserve direct-before-firmware execution order.
GUESTS = {**{k: v for k, v in GUESTS.items() if k not in PRODUCT | FIRMWARE},
          **{k: GUESTS[k] for k in ("test-keyboard", "test-terminal", "test-uefi-memory", "test-session", "test-data-disk",
                                    "test-installed-programs", "test-site", "test-site-publication", "test-site-publisher",
                                    "test-site-faults", "test-shared-disk", "test-uefi-kernel", "test-uefi", "test-uefi-direct")}}
# Five boots per entry path and one incompatible note. Neither aggregate runs this mixed suite.
GUESTS["test-image-extent"] = 11
# Only standalone test rules with a single-line header. The EFI kernel and
# memory tests share a rule, and the fixture has multiline prerequisites.
RECIPES = (DIRECT - {"test-fixture"}) | {"test-terminal", "test-keyboard", "test-session", "test-data-disk",
                                         "test-installed-programs", "test-site", "test-site-publication", "test-site-publisher",
                                         "test-site-faults", "test-shared-disk", "test-uefi", "test-uefi-direct"}
DOMAIN = {"test-fixture", "test-hosted-seam"}
CONSOLE = {"test-console-host", "test-terminal"}
# What reads a store on the product's data disk.
DATA_DISK = {"test-data-disk", "test-installed-programs", "test-site-publication", "test-site-publisher", "test-site-faults",
             "test-shared-disk"}
STORE = DOMAIN | DATA_DISK | {"test-host", "test-store-images", "test-program-disk", "test-boot", *STORAGE}
DISPLAY = DOMAIN | {"test-boot", "test-display", "test-display-refused", "test-short-replies"}
FALLBACK = "Shared code or unknown path"

# The area names are also the reasons printed by the planner. Keep execution
# independent of arbitrary file names, including when a file no longer exists.
RULES = {
    "Documentation": set(),
    "Heap retention": {"test-heap-retention"},
    "Console unit tests": {"test-console-host"},
    "Text rendering": CONSOLE,
    "Shared glyphs": CONSOLE | {"test-desktop", "test-graphics", "test-hosted-seam"},
    "Graphics": DOMAIN | {"test-host", "test-graphics", "test-layers", "test-pointer", "test-desktop"},
    "Desktop": {"test-desktop"},
    "Pointer": {"test-pointer", "test-desktop"},
    "Layers": {"test-layers"},
    "Display lives": DISPLAY | {"test-desktop", "test-layers", "test-uefi-kernel"},
    "Direct profile": {"test"},
    "Graphics capture": {"test-graphics"},
    "Shared capture": {"test-desktop", "test-display", "test-graphics", "test-layers"},
    "Shell": DOMAIN | {"test-desktop", "test-console-host", "test-uefi-kernel"},
    "Session lifetime": {"test-session"},
    "Terminal": CONSOLE | DOMAIN | {"test-session"},
    "Network link": DOMAIN | {"test-host", "test-net", "test-tcp", "test-site"},
    # The lives of the network service and its servers, which both the product and the network tests start.
    "Network startup": DOMAIN | {"test-net", "test-tcp", "test-site", "test-site-publication", "test-site-publisher", "test-site-faults",
                                 "test-shared-disk"},
    "Web site": DOMAIN | {"test-site", "test-site-format", "test-site-publication", "test-site-publisher", "test-site-faults"},
    "Site publisher": DOMAIN | {"test-site-publisher", "test-site-faults"},
    # The joint test publishes and reads as the site's own tests do.
    "Site publisher on the host": {"test-site-format", "test-site-publisher", "test-site-faults", "test-shared-disk"},
    "Keyboard and terminal": CONSOLE | DOMAIN | {"test-desktop", "test-pointer", "test-keyboard", "test-session"},
    "Product test helpers": {"test-harness", "test-console-host", "test-uefi-kernel", "test-desktop", "test-site"},
    "Console session": {"test-console-host", "test-uefi-kernel"},
    "Site test": {"test-site", "test-site-publication", "test-site-publisher", "test-site-faults", "test-shared-disk"},
    "Site publication test": {"test-host", "test-site-publication", "test-site-publisher", "test-site-faults", "test-shared-disk"},
    "Foreground application": {"test-console-host", "test-boot", "test-swift-apps", "test-uefi-kernel"},
    "Swift application tests": {"test-swift-apps"},
    "Display and console": DISPLAY | {"test-desktop", "test-pointer", "test-graphics", "test-layers", "test-console-host", "test-uefi-kernel"},
    "Direct display": DISPLAY,
    "Firmware loader and handoff": FIRMWARE,
    "Image extent fixtures": {"test-image-extent"},
    "Storage": STORE,
    "Block device and storage": STORE | {"test-disk-departures", "test-short-replies"},
    "Data disk": {"test-hosted-seam"} | DATA_DISK,
    "Data disk test": {"test-data-disk", "test-installed-programs"},
    # The host's tool and what it installs. The lists it writes are the guest's to read.
    "Program disk": {"test-host", "test-program-disk", "test-installed-programs", "test-shared-disk"},
    "Program library": DOMAIN | {"test-host", "test-program-disk", "test-data-disk", "test-installed-programs", "test-shared-disk"},
    "Installed programs test": {"test-installed-programs"},
    "Shared disk test": {"test-shared-disk"},
    "Disk refusal checks": {"test-harness", "test-unfit-disks"},
    "Storage traces": DOMAIN | {"test-host", "test-store-images", "test-storage-replay"},
    "Wake latency": {"test-wake-latency"},
    "Host unit tests": {"test-host"},
    # The kernels compile every library, so the embedded build and the host seam check it as well.
    "HTTP": DOMAIN | {"test-host", "test-site"},
    "Site format": DOMAIN | {"test-host", "test-site-format", "test-site-publication", "test-site-publisher", "test-site-faults"},
    "Site format on the host": {"test-host", "test-site-format", "test-site-publication", "test-site-publisher", "test-site-faults"},
    "Test harness": {"test-harness"},
    **{f"Recipe for {target}": {target} for target in RECIPES},
    # The four-core run invokes the ordinary boot recipe with different flags.
    "Recipe for test-boot": {"test-boot", "test-boot-smp4"},
    FALLBACK: FULL,
}


def classify(path):
    if path in ("Tests/Boot/heap-retention.py", "Tests/Guest/Boot/Memory/HeapRetention.swift"):
        return "Heap retention"
    if path.startswith("Tests/Build/guests/") and path.endswith(".txt"):
        return "Test harness"
    if path in ("README.md", "AGENTS.md", "CLAUDE.md", "READ_FIRST_PROJECT_CONTEXT.md",
                "Fonts/README.md", "Fonts/Terminus/README.md") or (
        path.startswith("docs/") and path.endswith((".md", ".png"))
    ):
        return "Documentation"
    # The license is packaged on the EFI disk. The glyphs are compiled into the terminal.
    if path == "Fonts/Terminus/OFL.txt":
        return "Firmware loader and handoff"
    if path in ("Tools/console-font.py", "Fonts/Terminus/ter-u16n.bdf.gz", "Fonts/Terminus/ter-u32n.bdf.gz"):
        return "Shared glyphs"
    if path in ("Tools/run-desktop.py", "Tools/DesktopWindow.swift", "Tests/Boot/check-desktop.py",
                "Tests/Guest/Boot/Graphics/DesktopBoot.swift",
                "Tests/Guest/Boot/Graphics/DesktopHost.swift"):
        return "Desktop"
    if path in ("Tests/Boot/check-pointer.py", "Tests/Guest/Boot/Graphics/InputLives.swift"):
        return "Pointer"
    if path.startswith(("Libraries/SomeGraphics/", "Tests/Guest/Domains/GraphicsDemo/")) or (
            path in ("Tests/Guest/Boot/Graphics/GraphicsBoot.swift", "Tests/Guest/Boot/Graphics/LayerBoot.swift")):
        return "Graphics"
    if path.startswith("Tools/LayerViewer/") or path in (
        "Tests/Boot/check-layers.py", "Tests/Boot/motion-metrics.py",
        "Tests/Guest/Boot/Graphics/FrameTimer.swift",
    ):
        return "Layers"
    if path.startswith(("Libraries/ShellSyntax/", "Protocols/ShellSession/", "Domains/Services/Shell/")) or path in (
        "System/Sessions/ShellHost.swift", "System/Sessions/ShellEndpoint.swift", "System/Sessions/ShellRights.swift",
        "System/Sessions/ShellAdmission.swift", "System/Sessions/ShellProgram.swift", "System/Sessions/LaunchDecision.swift",
        "System/Sessions/ShellResult+DomainEnd.swift", "System/Sessions/ShellHost+DataDisk.swift",
        "System/Sessions/InstalledLaunch.swift", "System/Sessions/LaunchImage.swift",
        "System/Sessions/PendingRequest.swift", "System/Sessions/PreparedStage.swift",
        "System/Sessions/ProgramRefusal+Reason.swift",
        "Tests/Build/Rejected/Domain/ShellOpensConsole.swift",
    ):
        return "Shell"
    if path.startswith("Tests/Guest/Peers/") or path in (
            "Tests/UEFI/HeldStacks.swift", "Tests/UEFI/Session.swift", "Tests/UEFI/ShellChecks.swift",
            "Tests/UEFI/ShellProgram+Session.swift", "Tests/UEFI/session.py"):
        return "Session lifetime"
    if path == "System/Profiles/Direct.swift":
        return "Direct profile"
    if path == "System/Startup/DisplayLives.swift":
        return "Display lives"
    if path.startswith(("Tests/LibraryTests/SomeGraphics/", "Tests/LibraryTests/HTTP/")):
        return "Host unit tests"
    if path.startswith("Protocols/SiteFormat/"):
        return "Site format"
    if path.startswith("Tests/LibraryTests/SiteFormat/") or path in ("Tools/site-format.py",
                                                                     "Tests/Build/site-format-test.py"):
        return "Site format on the host"
    if path.startswith("Libraries/HTTP/"):
        return "HTTP"
    if path.startswith(("Domains/Services/StaticSite/", "Site/")) or path == "Tools/site-content.py":
        return "Web site"
    if path.startswith("Domains/Services/SitePublisher/"):
        return "Site publisher"
    if path in ("Tools/publish-site.py", "Tests/Build/publish-site-test.py", "Tests/UEFI/site-publisher.py",
                "Tests/UEFI/site-faults.py"):
        return "Site publisher on the host"
    if path.startswith("System/Network/"):
        return "Network startup"
    if path == "Tests/UEFI/site.py":
        return "Site test"
    if path in ("Tests/UEFI/site-publication.py", "Tests/UEFI/site-publications.py",
                "Tests/LibraryTests/StoreFormat/SiteImageTests.swift"):
        return "Site publication test"
    if path == "Tests/Boot/check-graphics.py":
        return "Graphics capture"
    if path in ("Tests/Boot/check-display.py", "Tests/Guest/Boot/Graphics/ScreenHold.swift",
                "Tests/Boot/graphics-reference.py"):
        return "Shared capture"
    if path in ("Fonts/SwiftBird.txt", "Tests/UEFI/terminal.py") or (
        path.startswith("Fonts/Terminus/") and path.endswith(".bdf.gz")
    ):
        return "Text rendering"
    if path.startswith(("Tests/LibraryTests/RasterText/", "Tests/LibraryTests/KeyboardLayout/",
                        "Tests/LibraryTests/ShellSyntax/", "Tests/LibraryTests/ShellSession/")):
        return "Console unit tests"
    if path.startswith(("Domains/Drivers/NetworkDevice/", "Tests/Guest/Domains/NetworkProbe/",
                        "Domains/Services/NetworkService/",
                        "Protocols/NetworkLink/", "Protocols/Transport/", "Tests/Guest/Domains/StreamEcho/",
                        "Tests/Guest/Domains/StreamProbe/",
                        "Libraries/IPv4/", "Tests/LibraryTests/IPv4/",
                        "Libraries/TCP/", "Tests/LibraryTests/TCP/",
                        "Libraries/Ethernet/", "Tests/LibraryTests/Ethernet/", "Tests/Network/",
                        "Tests/Guest/Boot/Network/")) or path in (
        "Kernel/Support/Virtio/NetworkLayout.swift", "Kernel/someOS/NetworkQueue.swift",
    ):
        return "Network link"
    if path.startswith("Tests/SupportTests/"):
        return "Host unit tests"
    if path.startswith(("Domains/Services/Terminal/", "Libraries/RasterText/")):
        return "Terminal"
    # The terminal guest tests also exercise input and import the keyboard test helpers.
    if path.startswith(("Domains/Drivers/Keyboard/", "Libraries/KeyboardLayout/")) or path in (
        "System/Sessions/KeyboardInput.swift", "Tests/UEFI/keyboard.py"
    ):
        return "Keyboard and terminal"
    if path == "Tests/UEFI/product.py":
        return "Product test helpers"
    if path in ("System/Profiles/Interactive.swift",
                "System/Sessions/BootSession.swift", "System/Startup/GraphicalOutput.swift",
                "System/Sessions/ForegroundProgram.swift", "System/Sessions/ProgramGroup.swift"):
        return "Console session"
    # Commands and the Swift runtime run in the product. Only the Swift programs' kernel carries the Swift
    # test programs.
    if path.startswith(("Commands/", "Runtime/Swift/")):
        return "Foreground application"
    # The bundle's check runs in the boot of every program profile, and the check of the EFI kernels'
    # Core inputs before their boots.
    if path in ("Tests/Programs/check-bundle.py", "Tests/Build/check-core-inputs.py"):
        return FALLBACK
    if path.startswith("Tests/Programs/") or path in (
        "Tests/Guest/Boot/ApplicationsDemonstration.swift", "Tests/Guest/Boot/ArgumentsDemonstration.swift",
        "Tests/Guest/Boot/InputDemonstration.swift", "Tests/Guest/Boot/PipeDemonstration.swift",
        "Tests/Guest/Boot/StagedImageDemonstration.swift",
    ) or (path.startswith("Tests/Guest/Programs/") and path.endswith(".swift")):
        return "Swift application tests"
    if path.startswith("Tests/Guest/Domains/WakeLoad/") or path in (
        "Tests/Guest/Boot/Timing/WakeLatency.swift", "Tests/Boot/wake-latency.py", "Tests/Boot/wake-latency-test.py"
    ):
        return "Wake latency"
    if path.startswith(("Domains/Services/Compositor/", "Domains/Drivers/Display/", "Protocols/Screen/")):
        return "Display and console"
    if path.startswith("Tests/Guest/Domains/Painter/") or path == "Tests/Guest/Boot/DisplayDemonstration.swift":
        return "Direct display"
    if path == "Tests/UEFI/image-extent.py":
        return "Image extent fixtures"
    if path.startswith("Loader/") or path in (
        "Tools/uefi-image.py", "Tools/uefi-layout.py", "Tools/run-uefi.py", "Tools/check-payload.py",
        "Tests/UEFI/boot.py", "Tests/UEFI/kernel.S", "Tests/UEFI/kernel.ld"
    ):
        return "Firmware loader and handoff"
    if path == "Tests/Boot/unfit-disk.py":
        return "Disk refusal checks"
    if path.startswith(("Domains/Drivers/Disk/", "Tests/Guest/Domains/Scribe/", "Protocols/Block/")) or path in (
        "Tests/Guest/Boot/Storage/DiskDemonstration.swift", "Tools/disk-image.py"
    ):
        return "Block device and storage"
    if path.startswith(("Libraries/StoreTrace/", "Tests/Guest/Domains/Replayer/")):
        return "Storage traces"
    if path.startswith(("Tools/ProgramDisk/", "Tests/ToolTests/", "Tests/Guest/Installed/")):
        return "Program disk"
    if path.startswith(("Protocols/ProgramLibrary/", "Domains/Services/Programs/", "System/Programs/",
                        "Tests/LibraryTests/ProgramLibrary/")):
        return "Program library"
    if path == "System/Startup/DataDisk.swift":
        return "Data disk"
    if path == "Tests/UEFI/data-disk.py":
        return "Data disk test"
    if path == "Tests/UEFI/installed-programs.py":
        return "Installed programs test"
    if path == "Tests/UEFI/shared-disk.py":
        return "Shared disk test"
    if path.startswith(("Domains/Services/Storage/", "System/Storage/",
                        "Tests/Guest/Domains/Author/", "Tests/Guest/Domains/Reader/",
                        "Tests/Guest/Domains/Hoarder/", "Tests/Guest/Domains/Inspector/",
                        "Tests/Guest/Domains/Churner/", "Tests/Guest/Domains/Streamer/", "Protocols/Store/",
                        "Libraries/StoreFormat/", "Tests/LibraryTests/StoreFormat/")) or path in (
        "Tests/Guest/Boot/Storage/StorageTest.swift", "Tests/Guest/Boot/Storage/StorageDemonstration.swift",
        "Tests/Guest/Boot/Storage/StorageRound.swift", "Tests/Guest/Boot/Storage/StoreInspection.swift",
        "Tests/Guest/Boot/Storage/StorageLimitsDemonstration.swift",
        "Tests/Guest/Boot/Storage/StorageSpaceDemonstration.swift",
        "Tests/Guest/Boot/Storage/LargeValuesDemonstration.swift",
        "Tests/Guest/Boot/Storage/StorageReplayDemonstration.swift", "Tests/Boot/check-store.py",
        "Tests/Boot/check-storage-lives.sh", "Tests/Boot/check-store-images.sh", "Tests/Boot/damage-store.py",
        "Tests/Boot/keep-disk.py", "Tools/read-store.py"
    ):
        return "Storage"
    if path in ("Tests/Boot/harness-self-test.sh", "Tests/Boot/fake-qemu.sh",
                "Tests/Boot/unfit-disk-test.py", "Tests/UEFI/product-test.py", "Tests/Build/breakages-test.py", "Tests/Build/test-plan-test.py"):
        return "Test harness"
    return FALLBACK


# The root Makefile includes rule files in this form only, one level deep. Each revision's own
# include lines decide which files that revision's rules consist of.
INCLUDE_LINE = re.compile(rb"include \$\(MAKEFILE_DIR\)/(mk/[a-z0-9-]+\.mk)")
OTHER_INCLUDE = re.compile(rb"^ *(?:-|s)?include\b")
# Evidence key: the included files whose every change the expanded rules account for.
INCLUDES = "Included rule files"


def expand(data, read):
    """Splice each included rule file into the root text. None when an include is unusual or unreadable."""
    lines, included = [], []
    for line in data.split(b"\n"):
        match = INCLUDE_LINE.fullmatch(line)
        if match:
            name = match[1].decode()
            content = read(name)
            if content is None or name in included or any(
                    OTHER_INCLUDE.match(inner) for inner in content.split(b"\n")):
                return None
            included.append(name)
            lines.append(content.removesuffix(b"\n"))
        elif OTHER_INCLUDE.match(line):
            return None
        else:
            lines.append(line)
    return b"\n".join(lines), included


def revision_file(git, rev, name):
    """A regular file of a revision, or of the index when `rev` is empty."""
    entry = git("ls-tree", rev, "--", name) if rev else git("ls-files", "--stage", "--", name)
    return git("show", rev + ":" + name) if entry.startswith(b"100644 ") else None


def worktree_file(cwd, name):
    file = Path(cwd) / name
    if file.is_symlink() or not file.is_file() or file.stat().st_mode & stat.S_IXUSR:
        return None
    return file.read_bytes()


def expanded_snapshots(git, ancestor, cwd, snapshots):
    """Expand the merge base, HEAD, index and working tree, each with its own included files."""
    readers = [partial(revision_file, git, rev) for rev in (ancestor, "HEAD", "")]
    readers.append(partial(worktree_file, cwd))
    expanded, included = [], set()
    for data, read in zip(snapshots, readers):
        result = expand(data, read)
        if result is None:
            return None
        expanded.append(result[0])
        included.update(result[1])
    return expanded, included


def split_recipes(data):
    """Keep every byte outside simple, top-level test command blocks."""
    if any(token in data for token in (b"\0", b"\r", b".RECIPEPREFIX")):
        return None
    fixed, commands = [], {}
    depth = 0
    continued = False
    target = None
    for line in data.split(b"\n"):
        continuation, continued = continued, line.endswith(b"\\")
        if target and line.startswith(b"\t"):
            commands[target].append(line)
            continue
        if target and (continuation or not commands[target]):
            return None
        target = None
        fixed.append(line)
        if continuation or line.startswith(b"\t"):
            continue
        if re.match(rb"^ *(?:(?:override|export|private) +)*(?:define|ifeq|ifneq|ifdef|ifndef)\b", line):
            depth += 1
        elif re.match(rb"^ *(?:endef|endif)\b", line):
            depth -= 1
            if depth < 0:
                return None
        elif depth == 0 and line.startswith(b"test-"):
            header = re.fullmatch(rb"(test-[a-z0-9-]+):[ a-zA-Z0-9_$()|-]*", line)
            if header and header[1].decode() in RECIPES:
                target = header[1].decode()
                if target in commands:
                    return None
                commands[target] = []
    if depth or target or continued:
        return None
    return fixed, commands


def changed_recipes(git, ancestor, cwd, evidence=None):
    """Require the same regular file and rule structure at every Git boundary."""
    path = Path(cwd) / "Makefile"
    if not path.exists():
        return set()
    mode = path.lstat().st_mode
    if not stat.S_ISREG(mode) or mode & stat.S_IXUSR:
        return set()
    entries = [git("ls-tree", rev, "--", "Makefile") for rev in (ancestor, "HEAD")]
    entries.append(git("ls-files", "--stage", "--", "Makefile"))
    if any(not entry.startswith(b"100644 ") for entry in entries):
        return set()
    snapshots = [git("show", rev + ":Makefile") for rev in (ancestor, "HEAD", "")]
    snapshots.append(path.read_bytes())
    if evidence is not None:
        # Only a local checkout can read the included files at each boundary. Without them a change to
        # an included file is never a recipe edit, and the root's own recipes are compared alone.
        expansion = expanded_snapshots(git, ancestor, cwd, snapshots)
        if expansion is None:
            return set()
        snapshots, included = expansion
        evidence["Makefile"] = snapshots
        evidence[INCLUDES] = sorted(included)
    changed = set()
    original = split_recipes(snapshots[0])
    if original is None:
        return set()
    fixed, commands = original
    for data in snapshots[1:]:
        if data == snapshots[0]:
            continue
        parts = split_recipes(data)
        if parts is None:
            return set()
        other_fixed, other_commands = parts
        if fixed != other_fixed or commands.keys() != other_commands.keys():
            return set()
        changed.update(goal for goal in commands if commands[goal] != other_commands[goal])
    return changed


def changes(base, cwd=".", evidence=None):
    """Read each delta separately so reverting a staged edit cannot hide the path."""
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=cwd)

    def names(*args):
        return {os.fsdecode(p) for p in git(*args).split(b"\0") if p}

    if not base:
        raise ValueError("the comparison base cannot be empty")
    if git("rev-parse", "--show-prefix").strip():
        raise ValueError("run the planner from the repository root")
    if git("ls-files", "-u", "-z"):
        raise ValueError("resolve the index conflicts before selecting tests")
    revision = git("rev-parse", "--verify", "--end-of-options", base + "^{commit}").strip().decode()
    ancestor = git("merge-base", revision, "HEAD").strip().decode()
    diff = ("diff", "--no-renames", "--name-only", "-z")
    paths = (names(*diff, ancestor, "HEAD", "--") | names(*diff, "--cached", "HEAD", "--")
            | names(*diff, "--") | names("ls-files", "-z", "--others", "--exclude-standard"))
    # The boot's dispatch files (ENTRIES in the policy). A file missing from any snapshot leaves no evidence.
    for entry in ("Kernel/Core/Boot/KernelMain.swift", "Tests/Guest/Boot/DirectBoot.swift"):
        if evidence is None or entry not in paths:
            continue
        file = Path(cwd) / entry
        modes = [git("ls-tree", rev, "--", entry) for rev in (ancestor, "HEAD")]
        modes.append(git("ls-files", "--stage", "--", entry))
        if (file.is_file() and not file.is_symlink() and not file.stat().st_mode & stat.S_IXUSR
                and all(mode.startswith(b"100644 ") for mode in modes)):
            evidence[entry] = [git("show", rev + ":" + entry) for rev in (ancestor, "HEAD", "")] + [file.read_bytes()]
    rules = "Makefile" in paths or any(p.startswith("mk/") for p in paths)
    return paths, changed_recipes(git, ancestor, cwd, evidence) if rules else set()


def plan(paths, recipes=frozenset(), covered=frozenset()):
    """`covered` lists the included rule files whose changes are proven to be recipe edits."""
    by_area = defaultdict(list)
    for path in sorted(set(paths)):
        if (path == "Makefile" or path in covered) and recipes:
            for target in sorted(recipes):
                by_area[f"Recipe for {target}"].append(path)
        else:
            by_area[classify(path)].append(path)
    selected = {"lint"} if by_area else set()
    for area in by_area:
        selected.update(RULES[area])
    if "test" in selected:
        selected -= DIRECT
    if "test-host" in selected:
        selected.discard("test-console-host")
    if "test-uefi-kernel" in selected:
        selected -= PRODUCT
    # The loader runs its own keyboard and terminal rules. Likewise the
    # unfiltered host suite never executes the console filter in the root file.
    selected.update(recipes & {"test-keyboard", "test-terminal", "test-session", "test-data-disk", "test-installed-programs",
                               "test-site", "test-site-publication", "test-site-publisher", "test-site-faults",
                               "test-shared-disk", "test-console-host"})
    ordered = [target for target in GUESTS if target in selected]
    if set(ordered) != selected:
        raise ValueError("a selected target has no entry in the test inventory")
    return by_area, ordered, sum(GUESTS[t] for t in ordered)


def runner():
    """Use one checkout-local command for every nonempty plan, including host checks."""
    result = subprocess.run(["git", "config", "--local", "--get", "someos.testRunner"],
                            stdout=subprocess.PIPE, text=True)
    if result.returncode == 1:
        return ["make"]
    result.check_returncode()
    command = shlex.split(result.stdout)
    if not command:
        raise ValueError("empty someos.testRunner")
    return command


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default=os.environ.get("BASE", "main"))
    parser.add_argument("--phase", choices=("dev", "merge", "integration"), default=os.environ.get("PHASE", "merge"))
    parser.add_argument("--run", action="store_true", help="run the checks for the Git changes")
    parser.add_argument("paths", nargs="*", help="preview repository-relative paths without consulting Git")
    args = parser.parse_args()
    if args.run and args.paths:
        parser.error("explicit paths are for previews only")
    try:
        policy = runpy.run_path(str(Path(__file__).with_name("test-policy.py")))
        evidence = {}
        paths, recipes = (args.paths, set()) if args.paths else changes(args.base, evidence=evidence)
        by_area, targets, count = policy["select"](globals(), paths, recipes, args.phase, evidence=evidence)
        print("Simulated paths" if args.paths else f"Changes since the merge base with {ascii(args.base)}")
        policy["describe"](by_area, targets, count, args.phase)
        if args.run and targets:
            command = runner()
            return subprocess.run([*command, *targets]).returncode
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.error(f"Cannot select or start checks. {error}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
