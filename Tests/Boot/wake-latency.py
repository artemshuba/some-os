"""Run one empty kernel across four wake workloads. Only guest counts enter the statistics."""

import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys


REQUESTS = (5, 15) * 100
BLOCK = 20  # Require device interrupts during every ten pairs under load.
METRICS = ("p50_ms", "p95_ms", "p99_ms", "max_ms", "late", "over_tick", "ticks", "device_irqs")


def require(ok, message):
    if not ok:
        sys.exit(f"WAKE: {message}")


def measure(lines, system, cores, mode):
    headers = [i for i, line in enumerate(lines) if line.startswith("wake ")]
    require(len(headers) == 2, "missing or duplicate workload markers")
    first, end = headers
    header = re.fullmatch(rf"wake {mode} {cores} ([1-9][0-9]*) 100 4", lines[first])
    require(header, "unexpected configuration")
    hz = int(header[1])
    period = hz // 100
    timer = f"{system}: timer interrupt 27, counter at {hz} Hz, ticking at 100 Hz"
    cpus = f"{system}: cpus: {cores} started, each ticking on its own timer"
    require(period > 0 and timer in lines[:first] and cpus in lines[:first], "inconsistent startup")
    require(lines[end:] == ["wake complete", f"{system}: BOOT PASS"], "incomplete shutdown")
    samples = [line for line in lines if line.startswith("sample")]
    require(len(samples) == len(REQUESTS) and samples == lines[first + 1:end], "incomplete sample series")

    previous = block_irqs = 0
    delays = {ms: [] for ms in REQUESTS}
    for index, (line, ms) in enumerate(zip(samples, REQUESTS)):
        match = re.fullmatch(rf"sample {index} {ms} ([0-9]+) ([0-9]+) ([0-9]+) ([0-9]+)", line)
        require(match, f"invalid sample {index}")
        start, resumed, ticks, irqs = map(int, match.groups())
        require(start >= previous, f"counter went backwards at sample {index}")
        deadline = start + (ms * hz + 999) // 1000
        require(resumed >= deadline, f"early return at sample {index}")
        previous = resumed
        delays[ms].append((resumed - deadline, ticks, irqs))
        block_irqs += irqs
        if (index + 1) % BLOCK == 0:
            require(bool(block_irqs) == (mode == "io"), f"wrong interrupt load through sample {index}")
            block_irqs = 0

    # Nearest ranks in exactly 100 observations per duration, independently for each boot.
    for ms, rows in delays.items():
        late, ticks, irqs = zip(*rows)
        ordered = sorted(late)
        quantiles = [ordered[rank - 1] * 1000 / hz for rank in (50, 95, 99, 100)]
        yield ms, (*quantiles, sum(d > 0 for d in late), sum(d > period for d in late), sum(ticks), sum(irqs))


def report(configuration, rows):
    fields = []
    for name, values in zip(METRICS, zip(*rows)):
        bounds = [values[0]] if len(rows) == 1 else [min(values), max(values)]
        value = "..".join(f"{bound:.6f}" if isinstance(bound, float) else str(bound) for bound in bounds)
        fields.append(f"{name}={value}")
    print("WAKE", configuration, *fields, flush=True)


def main(kernel, folder, timeout, ticks, system, series, *preemption):
    require(series in ("sample", "full"), "use WAKE_SERIES=sample or full")
    repeats = 3 if series == "full" else 1
    flags = os.environ["QEMU_MACHINE_FLAGS"].split()
    require(flags.count("-smp") == 1 and "virtio-rng-device,max-bytes=4096,period=10" in flags,
            "expected one CPU count and the standard entropy rate")
    print("WAKE kernel SHA256", hashlib.sha256(Path(kernel).read_bytes()).hexdigest(), flush=True)
    results = {}
    for trial in range(1, repeats + 1):
        for cores in (1, 2):
            flags[flags.index("-smp") + 1] = str(cores)
            for mode in ("idle", "io"):
                output = Path(folder) / f"{trial}-{cores}-{mode}"
                print("WAKE", output, *flags, flush=True)
                subprocess.run(["sh", "Tests/Boot/boot-test.sh", "--expect", "pass", "--timeout", timeout,
                                "--qemu-arg", "-append", "--qemu-arg", f"wake={mode}", kernel, output],
                               env=dict(os.environ, QEMU_MACHINE_FLAGS=" ".join(flags)), check=True)
                subprocess.run(["sh", "Tests/Boot/check-exception-log.sh", "--expect", "power-off",
                                "--cores", str(cores), "--interrupts", ticks, *preemption,
                                output / "qemu.log"], check=True)
                lines = (output / "serial.log").read_text().splitlines()
                for ms, metrics in measure(lines, system, cores, mode):
                    key = f"cpus={cores} load={mode} ms={ms}"
                    report(f"boot={trial} {key}", [metrics])
                    results.setdefault(key, []).append(metrics)
    if repeats > 1:
        for key, rows in results.items():
            report(f"range {key}", rows)


if __name__ == "__main__":
    main(*sys.argv[1:])
