"""Select development checks from a local Git checkout. Explicit paths only preview a plan."""
import argparse
import os
import shlex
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
    **STORAGE, "test": 55, "test-keyboard": 4, "test-terminal": 8, "test-uefi-memory": 5,
    "test-uefi-kernel": 17, "test-uefi": 15, "test-uefi-direct": 1,
}
PRODUCT = {"test-terminal", "test-keyboard", "test-uefi-memory"}
FIRMWARE = {"test-uefi-kernel", "test-uefi", "test-uefi-direct"}
FULL = {"test"} | FIRMWARE
DIRECT = set(GUESTS) - FULL - PRODUCT - {"lint"}
DOMAIN = {"test-fixture", "test-hosted-seam"}
CONSOLE = {"test-console-host", "test-terminal"}
STORE = DOMAIN | {"test-host", "test-store-images", "test-boot", *STORAGE}
DISPLAY = DOMAIN | {"test-boot", "test-display", "test-display-refused", "test-short-replies"}
FALLBACK = "Shared code or unknown path"

# The area names are also the reasons printed by the planner. Keep execution
# independent of arbitrary file names, including when a file no longer exists.
RULES = {
    "Documentation": set(),
    "Console unit tests": {"test-console-host"},
    "Text rendering": CONSOLE,
    "Terminal": CONSOLE | DOMAIN,
    "Keyboard and terminal": CONSOLE | DOMAIN | {"test-keyboard"},
    "Console session": {"test-console-host", "test-uefi-kernel"},
    "Foreground application": {"test-console-host", "test-boot", "test-uefi-kernel"},
    "Display and console": DISPLAY | {"test-console-host", "test-uefi-kernel"},
    "Direct display": DISPLAY,
    "Firmware loader and handoff": FIRMWARE,
    "Storage": STORE,
    "Block device and storage": STORE | {"test-disk-departures", "test-short-replies"},
    "Disk refusal checks": {"test-harness", "test-unfit-disks"},
    "Storage traces": DOMAIN | {"test-host", "test-store-images", "test-storage-replay"},
    "Host unit tests": {"test-host"},
    "Test harness": {"test-harness"},
    FALLBACK: FULL,
}


def classify(path):
    if path in ("README.md", "AGENTS.md", "CLAUDE.md", "READ_FIRST_PROJECT_CONTEXT.md",
                "Fonts/README.md", "Fonts/Terminus/README.md") or (
        path.startswith("docs/") and path.endswith((".md", ".png"))
    ):
        return "Documentation"
    # The license is packaged on the EFI disk. The glyphs are compiled into the terminal.
    if path == "Fonts/Terminus/OFL.txt":
        return "Firmware loader and handoff"
    if path in ("Fonts/SwiftBird.txt", "Tools/console-font.py", "Tests/UEFI/terminal.py") or (
        path.startswith("Fonts/Terminus/") and path.endswith(".bdf.gz")
    ):
        return "Text rendering"
    if path.startswith(("Tests/LibraryTests/RasterText/", "Tests/LibraryTests/KeyboardLayout/")) or (
        path == "Tests/SupportTests/Formatting/ConsoleLineTests.swift"
    ):
        return "Console unit tests"
    if path.startswith("Tests/SupportTests/"):
        return "Host unit tests"
    if path.startswith(("Domains/Terminal/", "Libraries/RasterText/")):
        return "Terminal"
    # The terminal guest tests also exercise input and import the keyboard test helpers.
    if path.startswith(("Domains/Keyboard/", "Libraries/KeyboardLayout/")) or path in (
        "Kernel/Core/Boot/KeyboardInput.swift", "Tests/UEFI/keyboard.py"
    ):
        return "Keyboard and terminal"
    if path in ("Kernel/Core/Boot/ProductBoot.swift", "Kernel/Core/Boot/BootSession.swift",
                "Kernel/Core/Boot/GraphicalOutput.swift", "Kernel/Support/Formatting/ConsoleLine.swift",
                "Tests/UEFI/product.py"):
        return "Console session"
    if path.startswith("Programs/swift/") or path == "Kernel/Core/Boot/ForegroundProgram.swift":
        return "Foreground application"
    if path.startswith(("Domains/Compositor/", "Domains/Display/", "Protocols/Screen/")):
        return "Display and console"
    if path.startswith("Domains/Painter/") or path in (
        "Kernel/Core/Boot/DisplayDemonstration.swift", "Kernel/Core/Boot/DisplayLives.swift",
        "Tests/Boot/check-display.py"
    ):
        return "Direct display"
    if path.startswith("Loader/") or path in (
        "Tools/uefi-image.py", "Tools/uefi-layout.py", "Tools/run-uefi.py",
        "Tests/UEFI/boot.py", "Tests/UEFI/kernel.S", "Tests/UEFI/kernel.ld"
    ):
        return "Firmware loader and handoff"
    if path == "Tests/Boot/unfit-disk.py":
        return "Disk refusal checks"
    if path.startswith(("Domains/Disk/", "Domains/Scribe/", "Protocols/Block/")) or path in (
        "Kernel/Core/Boot/DiskDemonstration.swift", "Tools/disk-image.py"
    ):
        return "Block device and storage"
    if path.startswith(("Libraries/StoreTrace/", "Domains/Replayer/")):
        return "Storage traces"
    if path.startswith(("Domains/Storage/", "Domains/Author/", "Domains/Reader/", "Domains/Hoarder/",
                        "Domains/Inspector/", "Domains/Churner/", "Domains/Streamer/", "Protocols/Store/",
                        "Libraries/StoreFormat/", "Tests/LibraryTests/StoreFormat/")) or path in (
        "Kernel/Core/Boot/StorageTest.swift", "Kernel/Core/Boot/StorageDemonstration.swift",
        "Kernel/Core/Boot/StorageRound.swift", "Kernel/Core/Boot/StorageLives.swift",
        "Kernel/Core/Boot/StoreRight.swift", "Kernel/Core/Boot/StoreInspection.swift",
        "Kernel/Core/Boot/InspectionRight.swift", "Kernel/Core/Boot/StorageLimitsDemonstration.swift",
        "Kernel/Core/Boot/StorageSpaceDemonstration.swift", "Kernel/Core/Boot/LargeValuesDemonstration.swift",
        "Kernel/Core/Boot/StorageReplayDemonstration.swift", "Tests/Boot/check-store.py",
        "Tests/Boot/check-storage-lives.sh", "Tests/Boot/check-store-images.sh", "Tests/Boot/damage-store.py",
        "Tests/Boot/keep-disk.py", "Tools/read-store.py"
    ):
        return "Storage"
    if path in ("Tests/Boot/harness-self-test.sh", "Tests/Boot/fake-qemu.sh",
                "Tests/Boot/unfit-disk-test.py", "Tests/Build/breakages-test.py", "Tests/Build/test-plan-test.py"):
        return "Test harness"
    return FALLBACK


def changes(base, cwd="."):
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
    return (names(*diff, ancestor, "HEAD", "--") | names(*diff, "--cached", "HEAD", "--")
            | names(*diff, "--") | names("ls-files", "-z", "--others", "--exclude-standard"))


def plan(paths):
    by_area = defaultdict(list)
    for path in sorted(set(paths)):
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
    ordered = [target for target in GUESTS if target in selected]
    if set(ordered) != selected:
        raise ValueError("a selected target has no entry in the test inventory")
    return by_area, ordered, sum(GUESTS[t] for t in ordered)


def runner():
    """Only guest plans may opt in to a checkout-local replacement for make."""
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
    parser.add_argument("--run", action="store_true", help="run the checks for the Git changes")
    parser.add_argument("paths", nargs="*", help="preview repository-relative paths without consulting Git")
    args = parser.parse_args()
    if args.run and args.paths:
        parser.error("explicit paths are for previews only")
    try:
        by_area, targets, count = plan(args.paths or changes(args.base))
        print("Simulated paths" if args.paths else f"Changes since the merge base with {ascii(args.base)}")
        for area, files in by_area.items():
            print(f"{area}: {', '.join(map(ascii, files))}")
            print("  Checks:", " ".join(sorted(RULES[area])) or "lint")
        print("Selected:", " ".join(targets) or "no changes, no tests selected")
        print("Expected QEMU boots:", count, flush=True)
        if "test" in targets:
            print("Build-system checks, deliberate breakages and long stress tests remain separate.", flush=True)
        if args.run and targets:
            command = runner() if count else ["make"]
            return subprocess.run([*command, *targets]).returncode
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.error(f"Cannot select or start checks. {error}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
