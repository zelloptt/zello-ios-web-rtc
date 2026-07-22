#!/usr/bin/env python3
"""Compare old-AGC vs new-AGC outputs sample-by-sample.

Usage: compare.py <dir_old> <dir_new>
Prints a per-file table (max |diff| in LSB, RMS diff, % samples differing,
diff-to-signal ratio in dB) and an overall summary line.

Stdlib only (no numpy) so it runs on a stock macOS python3.
"""

import array
import math
import os
import sys


def load(path):
    data = array.array("h")
    with open(path, "rb") as f:
        data.frombytes(f.read())
    if sys.byteorder == "big":
        data.byteswap()
    return data


def main():
    dir_old, dir_new = sys.argv[1], sys.argv[2]
    files = sorted(f for f in os.listdir(dir_old) if f.endswith(".s16le"))
    if not files:
        print("no outputs to compare")
        sys.exit(2)

    print(f"{'file':<24} {'samples':>9} {'max|d|':>7} {'RMSdiff':>9} {'%diff':>7} {'d/s dB':>8}")
    worst = float("-inf")
    mismatch = False
    for f in files:
        a = load(os.path.join(dir_old, f))
        b = load(os.path.join(dir_new, f))
        if len(a) != len(b):
            print(f"{f:<24} LENGTH MISMATCH {len(a)} vs {len(b)}")
            mismatch = True
            continue
        n = len(a)
        maxd = 0
        sumsq_d = 0
        sumsq_a = 0
        ndiff = 0
        for x, y in zip(a, b):
            d = y - x
            if d:
                ndiff += 1
                ad = abs(d)
                if ad > maxd:
                    maxd = ad
                sumsq_d += d * d
            sumsq_a += x * x
        rms = math.sqrt(sumsq_d / n) if n else 0.0
        sig = math.sqrt(sumsq_a / n) if n else 0.0
        pct = 100.0 * ndiff / max(1, n)
        ratio_db = 20 * math.log10(rms / sig) if rms > 0 and sig > 0 else float("-inf")
        ratio_str = f"{ratio_db:8.1f}" if ratio_db > float("-inf") else "    -inf"
        print(f"{f:<24} {n:>9} {maxd:>7} {rms:>9.3f} {pct:>6.2f}% {ratio_str}")
        worst = max(worst, ratio_db)

    print()
    if mismatch:
        print("RESULT: LENGTH MISMATCH — harness bug, outputs not comparable")
        sys.exit(1)
    if worst == float("-inf"):
        print("RESULT: BIT-EXACT — all outputs identical")
    else:
        print(f"RESULT: worst diff-to-signal ratio {worst:.1f} dB "
              f"(more negative = closer; < -40 dB is generally inaudible)")


if __name__ == "__main__":
    main()
