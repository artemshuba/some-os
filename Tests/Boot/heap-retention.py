"""Check the ordered serial record of each burst, including temporary page ownership."""
from hashlib import sha256
from pathlib import Path
import os
import subprocess
import sys
from typing import NamedTuple

PAGE = 4096
CYCLES = 18
PROBES = (2025, 8100)
PAYLOAD = {"empty": 0, "bulk": 1024**2, "holes": 1024**2, "ipc": 64 * 8, "large": 8 * 1024**2}
MATRIX = [(128, mode) for mode in ("empty", "ipc", "bulk", "holes", "large", "tail")]
MATRIX += [(40, mode) for mode in ("empty", "ipc", "tail")]


class Sample(NamedTuple):
    regions: int
    capacity: int
    live: int
    free: int
    buffers: int
    stacks: int
    slots: int
    identifiers: int

    @property
    def unused(self):
        # Heap.swift reserves a 32-byte header per region, outside all blocks.
        return self.capacity - 32 * self.regions - self.live


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def check(lines, mode, system):
    """Only records from the selected workload may appear between ready and completion."""
    start = next((i for i, line in enumerate(lines) if line.startswith(("retention", "probe"))), len(lines))
    records = iter(lines[start:])

    def take(*key):
        fields = next(records, "").split()
        require(fields[:len(key)] == list(key), f"expected {' '.join(key)}, got {' '.join(fields)}")
        return fields[len(key):]

    def snapshot(cycle, phase):
        fields = take("retention", mode, str(cycle), phase)
        require(len(fields) == len(Sample._fields) and all(x.isdecimal() for x in fields), "invalid sample")
        row = Sample(*map(int, fields))
        require(row.regions > 0 and row.unused >= 0 and row.capacity % PAGE == 0, "invalid heap counters")
        return row

    def probes(cycle, idle):
        results = []
        for pages in PROBES:
            outcome, free, buffers = take("probe", mode, str(cycle), str(pages))
            require(outcome in ("ok", "refused"), "unknown probe outcome")
            used = pages if outcome == "ok" else 0
            require(0 <= int(free) == idle.free - used and int(buffers) == idle.buffers + used,
                    "probe page accounting mismatch")
            require(snapshot(cycle, "restored") == idle, "probe left resources behind")
            results.append(outcome)
        return "/".join(results)

    ready = snapshot("-", "ready")
    base = snapshot("-", "base")
    require(base[4:] == ready._replace(slots=ready.slots + 2)[4:], "unexpected fixture resources")
    require((ready.free - base.free) * PAGE == base.capacity - ready.capacity, "fixture balance mismatch")
    previous = ready

    def account(row):
        nonlocal previous
        require(row.capacity >= previous.capacity and row.regions >= previous.regions
                and (row.regions == previous.regions) == (row.capacity == previous.capacity),
                "inconsistent heap growth")
        require((base.free - row.free) * PAGE == row.capacity - base.capacity, "page balance mismatch")
        previous = row

    account(base)
    idle = base
    pressure = {"base": probes("-", idle)}
    growth = []
    peak = base
    idle_points = []
    for cycle in range(0 if mode == "tail" else 1, CYCLES + 1):
        before = snapshot(cycle, "before")
        require(before == idle, "idle changed between cycles")
        workload = ("large" if cycle == 0 else "ipc") if mode == "tail" else mode
        phases = [("held", PAYLOAD[workload])]
        if mode == "holes":
            phases += [("gaps", 512 * 1024), ("refill", 1280 * 1024)]
        for phase, size in phases + [("idle", 0)]:
            row = snapshot(cycle, phase)
            account(row)
            require(row[4:] == base[4:], "unrelated resources changed")
            require(phase == "idle" or row.live >= before.live + size, "payload missing at peak")
            require(mode != "empty" or row == base, "empty control changed")
            if row.live > peak.live:
                peak = row
        idle = row
        if cycle:
            idle_points.append(idle)
        if idle.live != base.live:
            print(f"HEAP live delta at idle cycle {cycle}: {idle.live - base.live}", flush=True)
        if idle.capacity != before.capacity:
            growth.append((cycle, idle.capacity - before.capacity))
        if cycle in (0, 1, CYCLES):
            pressure[cycle] = probes(cycle, idle)
    end = snapshot("-", "end")
    account(end)
    require(end[4:] == ready[4:], "fixture kept resources")
    require(list(records) == ["retention complete", f"{system}: BOOT PASS"], "missing or extra final records")
    # Under the present policy capacity is monotonic. The last idle therefore also gives
    # the maximum capacity and minimum free frame count outside the probes.
    plateau = all(point == idle_points[1] for point in idle_points[2:])
    print(f"HEAP {mode} base={base[:4]} peakLive={peak[:4]} first={idle_points[0][:4]} idle={idle[:4]} "
          f"unusedDelta={idle.unused - base.unused} retainedPages={base.free - idle.free} "
          f"growth={growth} plateau={plateau} probes={pressure}", flush=True)


def check_rejections(lines, mode, system):
    """Replay a validated boot with one duplicate point and with one frame missing."""
    i = next(i for i, line in enumerate(lines) if line.startswith(f"retention {mode} 1 held "))
    fields = lines[i].split()
    free = 4 + Sample._fields.index("free")
    fields[free] = str(int(fields[free]) - 1)
    for replacement, reason in (([lines[i], lines[i]], "expected retention"),
                                ([" ".join(fields)], "page balance mismatch")):
        try:
            check(lines[:i] + replacement + lines[i + 1:], mode, system)
        except ValueError as error:
            if str(error).startswith(reason):
                continue
            raise
        raise ValueError(f"checker missed corruption, expected {reason}")


def main(kernel, folder, timeout, ticks, start, system, series):
    require(series in ("sample", "full"), "use HEAP_SERIES=sample or full")
    print(f"HEAP sha256={sha256(Path(kernel).read_bytes()).hexdigest()} flags={os.environ['QEMU_MACHINE_FLAGS']}",
          flush=True)
    cases = MATRIX if series == "full" else [(128, "holes"), (40, "tail")]
    for repeat in range(1, 4 if series == "full" else 2):
        for ram, mode in cases:
            output = Path(folder) / f"{repeat}-{ram}-{mode}"
            print(f"HEAP run={repeat} ramMiB={ram} mode={mode}", flush=True)
            memory = f"{system}: memory {start}..<{int(start, 16) + ram * 1024**2:#018x}"
            subprocess.run(["sh", "Tests/Boot/boot-test.sh", "--expect", "pass", "--timeout", timeout,
                            "--expect-line-start", memory, "--qemu-arg", "-m", "--qemu-arg", f"{ram}M",
                            "--qemu-arg", "-append", "--qemu-arg", f"retention={mode}", kernel, output], check=True)
            subprocess.run(["sh", "Tests/Boot/check-exception-log.sh", "--expect", "power-off",
                            "--cores", "2", "--interrupts", ticks, output / "qemu.log"], check=True)
            lines = (output / "serial.log").read_text().splitlines()
            require(f"{system}: cpus: 2 started, each ticking on its own timer" in lines, "wrong CPU count")
            check(lines, mode, system)
            if repeat == 1 and mode == "holes":
                check_rejections(lines, mode, system)


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except ValueError as error:
        sys.exit(f"HEAP: {error}")
