"""Check the composition compiled into Core against the successful build record.

Usage: check-core-inputs.py <direct|product|efi-test|session|site> <build folder>

Tools/build-step.sh records the generation, NUL-separated command arguments and
digests of prerequisites. Check both lists independently so that a source that
compiles but does not trigger a rebuild on edits also fails.
"""
import pathlib
import sys

# Keep these expectations independent of the Makefile and the state of the build folder.
GUEST_SOURCES = "Tests/Guest/"
GUEST_MODULES = "/modules/Domains/Guest"
PRODUCT_MODULES = ("/modules/Domains/Drivers", "/modules/Domains/Services")
INTERACTIVE = {
    "System/Profiles/Interactive.swift",
    "System/Startup/DataDisk.swift",
    "System/Startup/DisplayLives.swift",
    "System/Startup/GraphicalOutput.swift",
    "System/Sessions/BootSession.swift",
    "System/Programs/InstalledPrograms.swift",
    "System/Programs/ProgramInquiry.swift",
    "System/Programs/ProgramSource.swift",
    "System/Sessions/ForegroundProgram.swift",
    "System/Sessions/InstalledLaunch.swift",
    "System/Sessions/KeyboardInput.swift",
    "System/Sessions/LaunchDecision.swift",
    "System/Sessions/LaunchImage.swift",
    "System/Sessions/PendingRequest.swift",
    "System/Sessions/PreparedStage.swift",
    "System/Sessions/ProgramGroup.swift",
    "System/Sessions/ProgramRefusal+Reason.swift",
    "System/Sessions/ShellAdmission.swift",
    "System/Sessions/ShellEndpoint.swift",
    "System/Sessions/ShellHost+DataDisk.swift",
    "System/Sessions/ShellHost.swift",
    "System/Sessions/ShellProgram.swift",
    "System/Sessions/ShellResult+DomainEnd.swift",
    "System/Sessions/ShellRights.swift",
    "System/Storage/InspectionRight.swift",
    "System/Storage/StorageDomains.swift",
    "System/Storage/StorageLives.swift",
    "System/Storage/StoreRight.swift",
    "System/Storage/SupervisedStoreRight.swift",
}
DIRECT = {
    "System/Profiles/Direct.swift",
    "System/Startup/DisplayLives.swift",
    "System/Sessions/LaunchDecision.swift",
    "System/Sessions/ShellProgram.swift",
    "System/Sessions/ShellResult+DomainEnd.swift",
    "System/Sessions/ShellRights.swift",
    "System/Storage/InspectionRight.swift",
    "System/Storage/StorageDomains.swift",
    "System/Storage/StorageLives.swift",
    "System/Storage/StoreRight.swift",
    "System/Storage/SupervisedStoreRight.swift",
}
# The servers whose test build takes requests to break something.
SITE_SERVICES = ("StaticSite", "SitePublisher")
# Both compositions compile the lives of the network: the product starts them, and the network tests do.
NETWORK = {
    "System/Network/IPv4Life.swift",
    "System/Network/ListenerSource.swift",
    "System/Network/NetworkLives.swift",
    "System/Network/NetworkStartup.swift",
    "System/Network/PublisherLives.swift",
    "System/Network/ServiceSeeds.swift",
    "System/Network/SiteLives.swift",
    "System/Network/SiteStorage.swift",
    "System/Network/StreamServerLink.swift",
    "System/Network/StreamServerLives.swift",
    "System/Network/SupervisedServer.swift",
}
INTERACTIVE |= NETWORK
DIRECT |= NETWORK


def read(record):
    """The arguments and the input paths `record` lists."""
    _, _, rest = record.read_bytes().partition(b"\n")
    *arguments, hashes = rest.split(b"\0")
    inputs = [line.split(b"  ", 1)[1] for line in hashes.splitlines() if b"  " in line]
    return [a.decode() for a in arguments], [i.decode() for i in inputs]


def problems(profile, folder):
    """What is wrong with the Core of the kernel in `folder`, and the number of its Swift sources."""
    record = folder / "objects/Core.o.inputs"
    if not record.is_file():
        return [f"{record} is missing: build the kernel first"], 0
    arguments, inputs = read(record)
    found = []
    direct = profile == "direct"
    session = profile == "session"
    site = profile == "site"
    expected = DIRECT if direct else INTERACTIVE
    if session:
        expected = expected - {"System/Profiles/Interactive.swift", "System/Startup/DataDisk.swift"}
    for label, paths in (("argument", arguments), ("dependency", inputs)):
        actual = {item for item in paths if item.startswith("System/")}
        for source in sorted(expected - actual):
            found.append(f"missing {label} {source}")
        for source in sorted(actual - expected):
            found.append(f"unexpected {label} {source}")
        for source in ("Tests/UEFI/HeldStacks.swift", "Tests/UEFI/Session.swift", "Tests/UEFI/ShellChecks.swift",
                       "Tests/UEFI/ShellProgram+Session.swift"):
            if (source in paths) != session:
                found.append(f"wrong {source} {label} for {profile}")
        if not any(item.startswith("Kernel/Core/") for item in paths):
            found.append(f"no kernel {label}")
        if direct:
            if "Tests/Guest/Boot/DirectBoot.swift" not in paths:
                found.append(f"missing DirectBoot {label}")
        else:
            for item in paths:
                if item.startswith(GUEST_SOURCES) or GUEST_MODULES in item:
                    found.append(f"Core was compiled from {item}")
    for flag, required in (("-DEFI_KERNEL", not direct), ("-DEFI_TEST", profile == "efi-test"),
                           ("-DSESSION_TEST", session), ("-DSITE_TEST", site)):
        if (flag in arguments) != required:
            found.append(f"wrong {flag} setting for {profile}")
    for service in ("Terminal", "Compositor", "Shell", "StaticSite", "SitePublisher"):
        module = folder / f"modules/Domains/Services/{service}.swiftmodule.inputs"
        if not module.is_file():
            found.append(f"missing {service} module record")
            continue
        command, dependencies = read(module)
        if "Tools/check-domain.sh" not in command or "-package-name" in command:
            found.append(f"{service} missing domain restrictions")
        if service in SITE_SERVICES and ("-DSITE_TEST" in command) != site:
            found.append(f"wrong -DSITE_TEST setting in {service} for {profile}")
        peer = session and service not in SITE_SERVICES
        expected_peer = {f"Tests/Guest/Peers/{service}Peer.swift"} if peer else set()
        for paths in (command, dependencies):
            if {p for p in paths if p.startswith(GUEST_SOURCES)} != expected_peer:
                found.append(f"wrong test peers in {service} for {profile}")
    searched = [arguments[i + 1] for i, argument in enumerate(arguments[:-1]) if argument == "-I"]
    required_modules = PRODUCT_MODULES + (GUEST_MODULES,) if direct else PRODUCT_MODULES
    for folder_name in required_modules:
        if not any(path.endswith(folder_name) for path in searched):
            found.append(f"Core does not search {folder_name}")
    return found, sum(a.endswith(".swift") for a in arguments)


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ("direct", "product", "efi-test", "session", "site"):
        sys.exit("usage: check-core-inputs.py <direct|product|efi-test|session|site> <build folder>")
    profile, name = sys.argv[1:]
    found, sources = problems(profile, pathlib.Path(name))
    for problem in found:
        print(f"CORE INPUTS: FAIL {name}: {problem}")
    if found:
        sys.exit(1)
    print(f"CORE INPUTS: {name} compiles the {profile} composition from {sources} sources")


if __name__ == "__main__":
    main()
