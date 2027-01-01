# SPDX-License-Identifier: MIT
"""Snakehead 0.2 against 0.1 (docs/memory.md, "The shadow stack"): each program of measure.py
built by two compilers, each from its own checkout (so with its own runtime), in the release
profile with clang; their outputs checked equal at the small size, the time measured at the
large one (the median of RUNS runs, the two interleaved), the peak resident memory taken from
one more run, and the instructions counted under valgrind at the small size.

    BEFORE=/path/to/0.1/checkout RUNS=7 python bench/shadow_stack/versus.py [program ...]

BEFORE is a checkout of the older version with its compiler built (dune build); AFTER, this
checkout by default. Neither compiler is given SNAKEHEAD_SHADOW_STACK: each builds as it does by
default (0.1: no frames, so a stand-alone program never collects; 0.2: frames and safe points).
Builds go to build/versus/. Linux, clang++ and valgrind.
"""
import os
import statistics
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import measure  # noqa: E402  (its programs and helpers; it measures nothing when imported)

ROOT = Path(__file__).resolve().parent.parent.parent
BEFORE = Path(os.environ["BEFORE"])
AFTER = Path(os.environ.get("AFTER", ROOT))
RUNS = int(os.environ.get("RUNS", "7"))
BUILD = ROOT / "build" / "versus"


def build(tree, label, name, src):
    out = BUILD / f"{name}-{label}"
    env = dict(os.environ, SNAKEHEAD_NO_CACHE="1")
    env.pop("SNAKEHEAD_SHADOW_STACK", None)
    snk = tree / "_build/default/compiler/ocaml/src/cli/main.exe"
    r = subprocess.run([str(snk), "build", str(src), "--cc", "clang", "--release", '--config=profile.release.debug="none"', "--build-dir", str(out)],
                       env=env, capture_output=True, text=True, cwd=tree)
    if r.returncode:
        sys.exit(f"build {name} {label}:\n{r.stdout}\n{r.stderr}")
    return sorted(out.glob(f"*-release/{src.stem}.exe"))[0]


only = sys.argv[1:] or [p[0] for p in measure.PROGS]
print("| program | time, 0.1 → 0.2 | instructions | peak, 0.1 → 0.2 |")
print("|---|---|---|---|")
for name, src, _proj, big, small in measure.PROGS:
    if name not in only:
        continue
    exes = {"0.1": build(BEFORE, "0.1", name, src), "0.2": build(AFTER, "0.2", name, src)}
    outs = {k: measure.run(e, small)[0] for k, e in exes.items()}
    if outs["0.1"] != outs["0.2"]:
        sys.exit(f"{name}: the outputs differ")
    instr = {k: measure.instr(e, small) for k, e in exes.items()}
    times = {k: [] for k in exes}
    for _ in range(RUNS):
        for k, e in exes.items():
            times[k].append(measure.run(e, big)[1])
    med = {k: statistics.median(v) for k, v in times.items()}
    peak = {k: measure.peak_mb(e, big) for k, e in exes.items()}
    print(f"| {name} | {med['0.1']:.3f} → {med['0.2']:.3f} s ({med['0.2'] / med['0.1'] - 1:+.1%}) "
          f"| {instr['0.2'] / instr['0.1'] - 1:+.1%} | {peak['0.1']} → {peak['0.2']} MB |", flush=True)
