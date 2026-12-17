"""Summarize only observed endpoints. Host readiness and guest fence completion are distinct."""
import math
import re


def percentile(values, p):
    return sorted(values)[math.ceil(len(values) * p / 100) - 1]


def report(text, guest):
    groups = {}
    for fields in re.findall(r"\bsample ([0-9 ]+)", text):
        rate, frequency, event, wake, start, target, ready, end, skipped = map(int, fields.split())
        if not (frequency > 0 and event <= start <= ready <= end and target > wake):
            raise SystemExit("MOTION: invalid timestamp order")
        if rate and not wake <= start:
            raise SystemExit("MOTION: early sample")
        groups.setdefault(rate, []).append((frequency, event, wake, start, target, ready, end, skipped))

    if not {60, 120} <= groups.keys():
        raise SystemExit("MOTION: missing budget")
    if not guest and 0 not in groups:
        print("MOTION: macOS display link unavailable, timed software passes only")
    for rate, samples in groups.items():
        if rate and len(samples) < 3:
            raise SystemExit("MOTION: insufficient samples")
        previous = None
        delays = {"wake": [], "prepare": [], "age": []}
        missed = skipped = 0
        frequency, event = samples[0][:2]
        for hz, origin, wake, start, target, ready, end, lost in samples:
            if hz != frequency or origin != event or (previous and start < previous):
                raise SystemExit("MOTION: nonmonotonic sequence")
            if rate:
                period = (hz + rate // 2) // rate
                if target != wake + period or (previous and wake != following):
                    raise SystemExit("MOTION: schedule drift")
                following = target + lost * period
                if following < end or following - end > period:
                    raise SystemExit("MOTION: queued expired slot")
            previous = end
            missed += end > target
            skipped += lost
            delays["wake"].append(max(0, start - wake))
            delays["prepare"].append(ready - start)
            delays["age"].append(end - start)
        elapsed = (samples[-1][6] - samples[0][6]) / frequency
        fps = (len(samples) - 1) / elapsed if elapsed > 0 else 0
        label = "QEMU fence" if guest else "macOS ready"
        mode = f"{rate}Hz" if rate else "display-link"
        print(f"MOTION: {label} {mode} n={len(samples)} missed={missed} skipped={skipped} fps={fps:.2f}"
              f" first={(samples[0][6] - event) * 1000 / frequency:.3f}ms")
        for key, values in delays.items():
            quantiles = "/".join(f"{percentile(values, p) * 1000 / frequency:.3f}" for p in (50, 95, 99))
            print(f"MOTION: {label} {mode} {key} p50/p95/p99 {quantiles} ms")
    return sum(len(samples) for samples in groups.values())
