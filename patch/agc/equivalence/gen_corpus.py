#!/usr/bin/env python3
"""Deterministic PCM test corpus for the AGC equivalence harness.

Writes raw s16le mono files into the directory given as argv[1], for each
sample rate in RATES. Signals chosen to exercise the AGC's interesting
regimes: silence, quiet input (heavy gain), loud input (limiter), level
steps (adaptation transients), speech-like AM bursts, and broadband noise.

Stdlib only (no numpy) so it runs on a stock macOS python3.
"""

import array
import math
import os
import random
import sys

RATES = [8000, 16000, 32000]


def db(dbfs):
    return 10.0 ** (dbfs / 20.0)


def to_s16(xs):
    out = array.array("h")
    for x in xs:
        v = int(round(x * 32767.0))
        out.append(max(-32768, min(32767, v)))
    return out


def write(path, xs):
    data = to_s16(xs)
    if sys.byteorder == "big":
        data.byteswap()
    with open(path, "wb") as f:
        data.tofile(f)


def gen_for_rate(rate, outdir, rng):
    def secs(n):
        return int(n * rate)

    sigs = {}

    sigs["silence"] = [0.0] * secs(1.0)

    n = secs(3.0)
    sigs["sine_quiet"] = [db(-40) * math.sin(2 * math.pi * 440 * i / rate) for i in range(n)]

    n = secs(2.0)
    sigs["sine_loud"] = [db(-3) * math.sin(2 * math.pi * 440 * i / rate) for i in range(n)]

    # -40 dBFS -> -10 dBFS step halfway through
    n = secs(4.0)
    sigs["step"] = [
        (db(-40) if i < n // 2 else db(-10)) * math.sin(2 * math.pi * 300 * i / rate)
        for i in range(n)
    ]

    # speech-like: band-limited noise with syllabic on/off bursts
    n = secs(5.0)
    raw = [rng.gauss(0.0, 1.0) for _ in range(n + 8)]
    lp = [sum(raw[i : i + 8]) / 8.0 for i in range(n)]
    peak = max(abs(v) for v in lp) or 1.0
    speechish = []
    for i in range(n):
        t = i / rate
        am = 1.0 if math.sin(2 * math.pi * 3 * t) >= 0 else 0.0
        env = am * (0.3 + 0.7 * abs(math.sin(2 * math.pi * 0.4 * t)))
        speechish.append(lp[i] / peak * env * db(-25))
    sigs["speechlike"] = speechish

    n = secs(3.0)
    wn = [rng.gauss(0.0, 1.0) for _ in range(n)]
    peak = max(abs(v) for v in wn) or 1.0
    sigs["noise"] = [v / peak * db(-20) for v in wn]

    for name, sig in sigs.items():
        write(os.path.join(outdir, f"{name}_{rate}.s16le"), sig)


def main():
    outdir = sys.argv[1]
    os.makedirs(outdir, exist_ok=True)
    for rate in RATES:
        rng = random.Random(20260722)  # fixed seed, same noise per rate
        gen_for_rate(rate, outdir, rng)
    print(f"corpus written to {outdir}")


if __name__ == "__main__":
    main()
