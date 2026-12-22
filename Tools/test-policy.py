"""Turn the checkout's change inventory into a development or merge run."""
from pathlib import Path
import re

# The scratch build only copies the root Makefile, the rule files in mk/ and direct kernel inputs.
BUILD_INPUTS = {"Tools/build-step.sh", "Tools/build-picolibc.sh", "Tools/build-concurrency.sh",
                "Tools/check-domain.sh", "Tools/system-name.sh"}
PLANNER = {"Tools/test-plan.py", "Tools/test-policy.py", "Tests/Build/test-plan-test.py"}
# The scripts of the build's own checks: test-build-system runs the first, which runs the second.
BUILD_CHECKS = {"Tests/Build/build-system-test.sh", "Tests/Build/bitmap-inputs.sh"}


def breakages(paths, root, changed_only=False):
    """Include changed cases and cases that edit a changed file. Never pass an empty ONLY."""
    selected = []
    for case in sorted((Path(root) / "Tests/Breakages").glob("*.txt")):
        if changed_only and f"Tests/Breakages/{case.name}" not in paths:
            continue
        fields = case.read_text().split("--- old", 1)[0].splitlines()
        subjects = [line[6:].strip() for line in fields if line.startswith("file: ")]
        if len(subjects) != 1:
            raise ValueError(f"invalid breakage subject in {case.name}")
        if f"Tests/Breakages/{case.name}" in paths or subjects[0] in paths:
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]*", case.stem):
                raise ValueError(f"invalid breakage name {case.name!r}")
            selected.append(case.stem)
    return selected


POLICY_VERSION = 2
ENTRY = "Kernel/Core/Boot/KernelMain.swift"
# The boot's dispatch: the entry, and the direct boot it hands the self-test arms of the direct image to.
# A change to either is a registration only when every snapshot of that file shows it is one.
ENTRIES = (ENTRY, "Tests/Guest/Boot/DirectBoot.swift")
DEVICE_FILES = {
    "Kernel/Core/Boot/DiscoveredMachine.swift", "Kernel/Core/Devices/DeviceLine.swift",
    "Kernel/Core/Devices/VirtioPort.swift", "Kernel/Core/Domains/DomainServices+Virtio.swift",
    "Kernel/Support/Interrupts/DeviceLineState.swift", "Kernel/someOS/VirtioDevice.swift",
    "Kernel/someOS/VirtioError.swift", "Kernel/someOS/VirtioRequest.swift",
}
CHANNEL_FILES = {
    "Kernel/Core/Domains/Channel.swift", "Kernel/Core/Domains/SlotContent.swift",
    "Kernel/someOS/KernelServices.swift", "Kernel/someOS/WaitSide.swift",
}
# What runs in the guest: a change to any of it boots the kernel at least once.
GUEST_FOLDERS = ("Domains/", "Libraries/", "Kernel/", "System/", "Protocols/", "Commands/", "Runtime/", "Tests/Guest/")
APP_FILES = {
    "Kernel/Arch/aarch64/Box/BundledProgram.swift", "Kernel/Arch/host-stub/Box/BundledProgram.swift",
    "Kernel/Core/Domains/HardwareDomain.swift", "Kernel/Core/Domains/HardwareDomain+Bundle.swift",
    "Kernel/Core/Domains/ProgramImage.swift", "Kernel/Core/Domains/StagedImage.swift",
    "Kernel/Core/Domains/BoxHandles.swift",
    "Kernel/Core/Domains/ConsoleInput.swift", "Kernel/Core/Domains/BoxInput.swift",
    "Kernel/Core/Domains/BoxOutput.swift", "Kernel/Core/Domains/BytePipe.swift",
    "Runtime/ABI/box.ld", "Runtime/C/start.c",
}
# Only Swift programs in boxes run this heap. The blocks under it are the kernel's too.
APP_HEAP_FILES = {"Kernel/Support/Box/BoxHeap.swift", "Kernel/Support/Box/BoxHeapRefusal.swift"}
# Only Swift programs in boxes read the system's version with these, through ProcessInfo.
APP_IDENTITY_FOLDER = "Kernel/Support/Identity/"


def entry_scope(data, features):
    """Remove only complete, recognized self-test arms and network discovery wiring."""
    text = data.decode()
    if "test-swift-apps" in features:
        text = re.sub(r"(?m)^ +#elseif SELFTEST_SWIFT_APPS\n +ApplicationsDemonstration\.run"
                      r"\(writingTo: &machine.console\)\n +endBoot\(writingTo: machine.console\)\n", "", text)
    if "test-net" in features:
        text = re.sub(r"(?m)^ +#elseif SELFTEST_NET\n +NetworkDemonstration\.run"
                      r"\(over: machine.network, writingTo: &machine.console\)\n"
                      r" +endBoot\(writingTo: machine.console\)\n", "", text)
        text = re.sub(r"(?m)^ +let network = try\? virtio\.take\(\.network\)\n", "", text)
        text = re.sub(r"return DiscoveredMachine\(\s*console: console, network: network, "
                      r"clock: clock, entropy: entropy, block: block, gpu: gpu\s*\)",
                      "return DiscoveredMachine(console: console, clock: clock, entropy: entropy, block: block, gpu: gpu)",
                      text)
    return text


# The lists a self-test kernel is registered in: all of them, and the one of its program profile.
SELFTEST_LISTS = ("SELFTEST_KERNELS :=", "SELFTEST_KERNELS_EMPTY :=", "SELFTEST_KERNELS_SWIFT_APPS :=",
                  "SELFTEST_KERNELS_DIRECT :=")
# The key of the Swift programs a change adds, whose declarations in mk/programs.mk are registrations,
# and the folders their sources are in.
PROGRAM_DECLARATIONS = "$(call program,"
PROGRAM_FOLDERS = ("Commands/", "Tests/Guest/Programs/")
# The folders whose subfolders are Swift modules, each with the list in mk/modules.mk a new one is
# registered in.
MODULE_REGISTRIES = (("Libraries", "SWIFT_LIBRARIES :="), ("Protocols", "PROTOCOLS :="),
                     ("Domains/Drivers", "DRIVER_DOMAINS :="), ("Domains/Services", "SERVICE_DOMAINS :="),
                     ("Tests/Guest/Domains", "GUEST_DOMAINS :="))


def build_scope(data, features, modules):
    """Keep shared definitions and recipes while ignoring registered feature additions."""
    if any(token in data for token in (b"\0", b"\r", b".RECIPEPREFIX")):
        raise ValueError("ambiguous make syntax")
    names = {goal[5:] for goal in features}
    rules = set(features)
    if "test-layers" in features:
        rules.update({"run-layers", "run-layer-viewer", "layer-reference"})
    result = []
    skip = False
    for line in data.decode().replace("\\\n", " ").splitlines():
        if line.startswith("\t"):
            if skip:
                continue
            if line in {"\t@$(MAKE) --no-print-directory " + goal for goal in features}:
                continue
            if line.startswith("\t$(SWIFT_FORMAT) lint ") and "test-layers" in features:
                line = line.replace(" Tools/LayerViewer", "")
        else:
            skip = False
            if not line or line.startswith("#"):
                continue
            if line.partition(":")[0] in rules and ":" in line:
                skip = True
                continue
            if line in {f"SELFTEST_KERNEL_DEFINES_{name} := -DSELFTEST_{name.upper().replace('-', '_')}"
                        for name in names}:
                continue
            if "test-swift-apps" in features:
                declared = re.match(r"^\$\(call program,[0-9]+,([a-z0-9]+),swift,", line)
                if declared and declared[1] in modules.get(PROGRAM_DECLARATIONS, ()):
                    continue
                if re.match(r"^(SWIFT_(PROGRAM_(SUPPORT|LIBRARY)|RUNTIME_(HEADERS|SOURCES|OBJECTS)|"
                            r"(HEAP|OUTPUT|INPUT)_(SOURCES|HEADER|OBJECT)|PROGRAM_HEADER|"
                            r"(OUTPUT|INPUT)_TEST(_OBJECT)?|RUNTIME_TEST(_C)?_FLAGS|APPS_(LINE|WELL|END_LINE)|"
                            r"(WORDS|INPUT|PIPE)_LINE|VERSION_(BANNER|NUMBERS))"
                            r"|swift-(apps-round|words|input|pipe)-arguments) :?= ", line):
                    continue
                if re.match(r"^(\$\((SWIFT_PROGRAM_OBJECTS|SWIFT_RUNTIME_OBJECTS|SWIFT_HEAP_OBJECT|"
                            r"SWIFT_OUTPUT_OBJECT|SWIFT_INPUT_OBJECT|SWIFT_PROGRAM_IMAGES|C_PROGRAM_IMAGES)\) *)+:", line):
                    skip = True
                    continue
                if line.startswith("PROGRAM_OBJECTS :="):
                    line = line.replace(" $(SWIFT_RUNTIME_OBJECTS)", "").replace(" $(SWIFT_HEAP_OBJECT)", "")
            # Only the modules present in this change can be newly registered.
            selftests = {header: names for header in SELFTEST_LISTS}
            for header, additions in {**modules, ".PHONY:": rules, **selftests}.items():
                if line.startswith(header + " "):
                    line = header + " " + " ".join(x for x in line[len(header):].split() if x not in additions)
                    break
        result.append(line)
    return result


def feature_edit(path, versions, features, paths):
    if not features or len(versions) != 4 or len(set(versions)) == 1:
        return False
    modules = {}
    for folder, var in MODULE_REGISTRIES:
        modules[var] = {p[len(folder)+1:].split("/")[0].removesuffix(".swift")
                        for p in paths if p.startswith(folder + "/")}
    # A Swift program is declared by the lowercase name of its source, a command's or a test's.
    modules[PROGRAM_DECLARATIONS] = {Path(p).stem.lower() for p in paths
                                     if p.startswith(PROGRAM_FOLDERS) and p.endswith(".swift")}
    try:
        scopes = [entry_scope(v, features) if path in ENTRIES else build_scope(v, features, modules)
                  for v in versions]
        return all(s == scopes[0] for s in scopes[1:])
    except ValueError:
        return False


def select(inventory, paths, recipes, phase="merge", root=".", evidence=None):
    """Select per area before removing overlaps so a broad consumer cannot hide a narrow one."""
    if phase not in ("dev", "merge", "integration"):
        raise ValueError("PHASE must be dev, merge or integration")
    paths = set(paths)
    evidence = evidence or {}
    guests = inventory["GUESTS"]
    fallback = inventory["FALLBACK"]
    # Included rule files count as the Makefile only where the evidence expanded them at every boundary.
    covered = set(evidence.get(inventory.get("INCLUDES"), ())) & paths
    areas, _, _ = inventory["plan"](paths, recipes, covered)
    features = {goal for area in areas for goal in inventory["RULES"][area]
                if goal in {"test-layers", "test-net", "test-swift-apps", "test-tcp"}}
    build = bool(paths & (BUILD_INPUTS | BUILD_CHECKS))
    for path in areas.pop(fallback, []):
        if path in PLANNER or path == "Tools/check-breakages.py" or (
                path.startswith("Tests/Breakages/") and path.endswith(".txt")):
            area = "Test harness"
        elif path == "Package.swift":
            area = "Host unit tests"
        elif path in BUILD_CHECKS:
            area = "Build checks"
        elif path in ("Tests/Lint/source-checks.sh", "Tests/Lint/boot-strings.sh"):
            area = "Lint"
        elif path in covered and feature_edit("Makefile", evidence.get("Makefile", []), features, paths):
            area = "Feature registration"
        elif path in (*ENTRIES, "Makefile") and feature_edit(path, evidence.get(path, []), features, paths):
            area = "Feature registration"
        elif path in DEVICE_FILES or path.startswith(("Kernel/Drivers/Virtio/", "Kernel/Support/Virtio/")):
            area = "Shared VirtIO"
        elif path in CHANNEL_FILES:
            area = "Domain services"
        elif path in APP_FILES:
            area = "Program loading"
        elif path in APP_HEAP_FILES:
            area = "Application heap"
        elif path.startswith(APP_IDENTITY_FOLDER) and path.endswith(".swift"):
            area = "Application identity"
        else:
            area = fallback
            build |= path == "Makefile" or path.startswith("mk/")
        areas[area].append(path)

    if phase == "integration":
        # Only for a tree that already passed branch acceptance.
        boot = any(a not in {"Documentation", "Lint", "Test harness", "Host unit tests",
                             "Console unit tests"} for a in areas)
        targets = ["test-boot"] if boot else []
        return areas, targets, sum(guests[t] for t in targets)

    dev = phase == "dev"
    extra = {
        "Feature registration": features,
        "Lint": {"lint"}, "Build checks": {"test-build-system"},
        "Domain services": {"test-host", "test-domain-stops", "test-boot"},
        "Shared VirtIO": {"test-host", "test-boot", "test-display", "test-short-replies",
                          "test-disk-departures", "test-keyboard"} | ({"test-net"} & guests.keys()),
        # Refuse both an absent program and a launch with no thread slot.
        "Program loading": {"test-boot", "test-domain-kernel-trap", "test-domain-stops", "test-console-writers"}
                           | ({"test-swift-apps", "test-stack-starvation"} & guests.keys()),
        "Application heap": {"test-host"} | ({"test-swift-apps"} & guests.keys()),
        "Application identity": {"test-host"} | ({"test-swift-apps"} & guests.keys()),
    }
    if dev:
        extra.update({
            fallback: {"test-host", "test-boot"},
            "Storage": {"test-host", "test-store"},
            "Block device and storage": {"test-host", "test-store", "test-short-replies"},
            "Keyboard and terminal": {"test-console-host", "test-keyboard"},
            "Shell": {"test-console-host", "test-session"},
            "Console session": {"test-console-host", "test-terminal", "test-session"},
            "Graphics": {"test-host", "test-graphics"},
            "Display lives": {"test-display", "test-layers", "test-terminal"},
            "Direct profile": {"test-boot", "test-net"},
            "Display and console": {"test-display", "test-console-host"},
            "Direct display": {"test-display"},
            "Firmware loader and handoff": {"test-uefi"},
            "Shared VirtIO": {"test-host", "test-net"} if "test-net" in features else {"test-host", "test-boot"},
            "Domain services": {"test-host"} if "test-net" in features else {"test-host", "test-domain-stops"},
            "Program loading": {"test-swift-apps"} if "test-swift-apps" in features else {"test-boot"},
        })
    else:
        # The display tests capture pixels. Exercise input through the product
        # without also scheduling the EFI memory-map suite.
        display = inventory["RULES"]["Display and console"]
        extra["Display and console"] = (display - {"test-uefi-kernel"}) | {"test-keyboard"}
    if "test-swift-apps" in features:
        extra["Foreground application"] = {"test-swift-apps"} if dev else {
            "test-swift-apps", "test-boot", "test-console-host", "test-keyboard"}
    targets = set()
    for area in areas:
        targets.update(extra[area] if area in extra else inventory["RULES"][area])
    if dev:
        targets -= inventory["DOMAIN"] - recipes
        if "Test harness" in areas and paths & PLANNER and all(
            p in PLANNER or p.startswith("Tests/Breakages/") for p in areas["Test harness"]
        ) and "test-harness" not in recipes:
            targets.discard("test-harness")
            targets.add("test-selection")
        if targets - {"lint", "test-build-system"}:
            targets -= {"lint", "test-build-system"}
    elif paths:
        targets.add("lint")
        if build:
            targets.add("test-build-system")
        if any(p.startswith(GUEST_FOLDERS) for p in paths):
            targets.add("test-boot")
    if paths and not targets:
        targets.add("lint")
    if "test" in targets:
        targets -= inventory["DIRECT"]
    if "test-host" in targets:
        targets.discard("test-console-host")
    if "test-uefi-kernel" in targets:
        targets -= inventory["PRODUCT"]
    targets.update(recipes & {"test-keyboard", "test-terminal", "test-session", "test-data-disk",
                               "test-installed-programs", "test-console-host"})
    ordered = [t for t in (*guests, "test-selection", "test-build-system") if t in targets]
    if set(ordered) != targets:
        raise ValueError(f"unregistered targets: {targets - set(ordered)}")
    count = sum(guests.get(t, 0) for t in ordered)
    if not dev and paths:
        # A registered feature brings its own acceptance cases. Ordinary
        # edits still select existing cases by subject, including planner fixes.
        has_cases = any(p.startswith("Tests/Breakages/") and p.endswith(".txt")
                        and (Path(root) / p).is_file() for p in paths)
        focused = has_cases and "Feature registration" in areas and fallback not in areas
        subjects = paths | PLANNER if "Tests/Build/test-plan-test.py" in paths else paths
        cases = breakages(subjects, root, changed_only=focused)
        if cases:
            ordered.extend(["test-breakages", "ONLY=" + " ".join(cases)])
    return areas, ordered, count


def describe(areas, targets, count, phase):
    print({"dev": "Development checks (not merge coverage)", "merge": "Branch acceptance",
           "integration": "Integration smoke check after branch acceptance"}[phase])
    for area, files in areas.items():
        print(f"{area}: {', '.join(map(ascii, files))}")
    print("Selected:", " ".join(t if not t.startswith("ONLY=") else repr(t) for t in targets)
          or "no additional checks")
    print("Expected QEMU boots:", count, flush=True)
    if "test-breakages" in targets or "test-build-system" in targets:
        print("Build-system and deliberate breakage checks are additional to this count.", flush=True)
