"""Checks what an EFI kernel's Core was compiled from: no guest boot scenario and no guest domain.

Usage: check-core-inputs.py <build folder> ...

Reads the record the build wrote beside each folder's Core object, `objects/Core.o.inputs`
(Tools/build-step.sh): its generation, the command's arguments separated by NUL bytes, then the
SHA-256 of each input. These are the inputs the last successful build of that object used, whether
it was clean or incremental. No argument and no input may lie in Tests/Guest, which holds the boot
scenarios and the domains only the direct kernel's tests run, or in the guest domains' module folder.
Core must still see the drivers' and the services' module folders, and compile from Kernel/Core.
Prints one line per folder.
"""
import pathlib
import sys

# Where the guest tests' sources live, and the module folder the build puts their domains in.
GUEST_SOURCES = "Tests/Guest/"
GUEST_MODULES = "/modules/Domains/Guest"

# The module folders the product's Core must search, and the folder its sources come from.
PRODUCT_MODULES = ("/modules/Domains/Drivers", "/modules/Domains/Services")
PRODUCT_SOURCES = "Kernel/Core/"


def read(record):
    """The arguments and the input paths `record` lists."""
    _, _, rest = record.read_bytes().partition(b"\n")
    *arguments, hashes = rest.split(b"\0")
    inputs = [line.split(b"  ", 1)[1] for line in hashes.splitlines() if b"  " in line]
    return [a.decode() for a in arguments], [i.decode() for i in inputs]


def problems(folder):
    """What is wrong with the Core of the kernel in `folder`, and the number of its Swift sources."""
    record = folder / "objects/Core.o.inputs"
    if not record.is_file():
        return [f"{record} is missing: build the kernel first"], 0
    arguments, inputs = read(record)
    found = []
    for item in arguments + inputs:
        if item.startswith(GUEST_SOURCES) or GUEST_MODULES in item:
            found.append(f"Core was compiled from {item}")
    searched = [arguments[i + 1] for i, argument in enumerate(arguments[:-1]) if argument == "-I"]
    for folder_name in PRODUCT_MODULES:
        if not any(path.endswith(folder_name) for path in searched):
            found.append(f"Core does not search {folder_name}")
    sources = [a for a in arguments if a.endswith(".swift")]
    if not any(source.startswith(PRODUCT_SOURCES) for source in sources):
        found.append(f"Core has no source in {PRODUCT_SOURCES}")
    return found, len(sources)


def main():
    if len(sys.argv) < 2:
        sys.exit("usage: check-core-inputs.py <build folder> ...")
    failed = False
    for name in sys.argv[1:]:
        found, sources = problems(pathlib.Path(name))
        for problem in found:
            print(f"CORE INPUTS: FAIL {name}: {problem}")
        if found:
            failed = True
        else:
            print(f"CORE INPUTS: {name} compiles Core from {sources} sources, with no guest scenario or domain")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
