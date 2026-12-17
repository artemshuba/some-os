"""Turn the checkout's change inventory into a development or merge run."""
from pathlib import Path
import re

# The scratch build only copies the root Makefile and direct kernel inputs.
BUILD_INPUTS = {"Tools/build-step.sh", "Tools/build-picolibc.sh", "Tools/build-concurrency.sh",
                "Tools/check-domain.sh", "Tools/system-name.sh"}
PLANNER = {"Tools/test-plan.py", "Tools/test-policy.py", "Tests/Build/test-plan-test.py"}


def breakages(paths, root):
    """Include changed cases and cases that edit a changed file. Never pass an empty ONLY."""
    selected = []
    for case in sorted((Path(root) / "Tests/Breakages").glob("*.txt")):
        fields = case.read_text().split("--- old", 1)[0].splitlines()
        subjects = [line[6:].strip() for line in fields if line.startswith("file: ")]
        if len(subjects) != 1:
            raise ValueError(f"invalid breakage subject in {case.name}")
        if f"Tests/Breakages/{case.name}" in paths or subjects[0] in paths:
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]*", case.stem):
                raise ValueError(f"invalid breakage name {case.name!r}")
            selected.append(case.stem)
    return selected


def include_host(targets, recipes):
    """Run host checks before guest boots, preserving any edited filter recipe."""
    if "test-host" in targets or "test" in targets:
        return
    if "test-console-host" in targets and "test-console-host" not in recipes:
        targets.remove("test-console-host")
    targets.insert(1 if "lint" in targets else 0, "test-host")


def select(inventory, paths, recipes, phase="merge", root="."):
    """Keep the original path inventory and aggregate rules, including branch-specific targets."""
    if phase not in ("dev", "merge"):
        raise ValueError("PHASE must be dev or merge")
    paths = set(paths)
    special = {path for path in paths if path in PLANNER or path == "Tools/check-breakages.py" or (
        path.startswith("Tests/Breakages/") and path.endswith(".txt"))}
    build_only = paths & {"Package.swift", "Tests/Build/build-system-test.sh"}
    regular = paths - special - build_only
    areas, targets, count = inventory["plan"](regular, recipes)
    if phase == "dev" and inventory["FALLBACK"] in areas:
        # Keep explicitly identified consumers. Never present this sample as merge coverage.
        shared = areas.pop(inventory["FALLBACK"])
        areas, targets, count = inventory["plan"](regular - set(shared), recipes)
        areas["Shared or unknown (development smoke check)"] = shared
        include_host(targets, recipes)
        if "test-boot" not in targets:
            targets.append("test-boot")
            count += inventory["GUESTS"]["test-boot"]
    if build_only:
        areas["Host package or build tests"] = sorted(build_only)
        if "Package.swift" in build_only:
            include_host(targets, recipes)
        if "Tests/Build/build-system-test.sh" in build_only:
            targets.append("test-build-system")
    if special:
        areas["Test tooling and cases"] = sorted(special)
        if "test" not in targets and "test-harness" not in targets:
            planner_only = paths & PLANNER and "Tools/check-breakages.py" not in paths
            targets.append("test-selection" if phase == "dev" and planner_only else "test-harness")
    if phase == "dev":
        if "lint" in targets and len(targets) > 1:
            targets.remove("lint")
    elif paths:
        if "lint" not in targets:
            targets.insert(0, "lint")
        build = paths & BUILD_INPUTS or ("Makefile" in paths and not recipes)
        if build and "test-build-system" not in targets:
            targets.append("test-build-system")
        subjects = paths | PLANNER if "Tests/Build/test-plan-test.py" in paths else paths
        cases = breakages(subjects, root)
        if cases:
            targets.extend(["test-breakages", "ONLY=" + " ".join(cases)])
    return areas, targets, count


def describe(areas, targets, count, phase):
    print("Development checks (not merge coverage)" if phase == "dev" else "Merge checks")
    for area, files in areas.items():
        print(f"{area}: {', '.join(map(ascii, files))}")
    print("Selected:", " ".join(t if not t.startswith("ONLY=") else repr(t) for t in targets)
          or "no changes, no tests selected")
    print("Expected QEMU boots:", count, flush=True)
    if "test-breakages" in targets or "test-build-system" in targets:
        print("Build-system and deliberate breakage checks are additional to this count.", flush=True)
