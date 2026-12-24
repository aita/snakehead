# SPDX-License-Identifier: MIT
"""Random programs under CPython 3.14, the compiled C++ (dev and release) and the VM.

    python tests/fuzz/fuzz.py [--seeds 0:100] [--target vm|dev|release]... [--jobs 4] [--out DIR]
                              [--shvm EXE] [--rejections] [--kind programs|tables|loops]

Each program of gen.py (or of tables.py: dicts and sets whose keys run code; or of loops.py: loops that change what they walk) is compiled and run; stdout, the exit status, the exception that escapes and
its frames must be CPython's. A failing program is kept as DIR/SEED.py with DIR/SEED.txt, what
differed; reduce.py makes it small. --rejections lists what the compiler refused, the most frequent
first (what the generator should not write, or might).
"""
from __future__ import annotations

import argparse
import multiprocessing
import os
import subprocess
import sys
import tempfile
import time
from collections import Counter
from concurrent.futures import ProcessPoolExecutor, as_completed
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import gen
import loops
import tables
from harness import ROOT, TARGETS, Result, examine, seeds
from oracle import require_oracle

KINDS = {"programs": gen, "tables": tables, "loops": loops}


def one(job: tuple[int, list[str], str, str, str]) -> tuple[int, Result]:
    seed, targets, shvm, work, kind = job
    folder = Path(work) / f"w{os.getpid()}"
    try:
        return seed, examine(KINDS[kind].program(seed), folder, targets, shvm)
    except Exception as e:
        return seed, Result(note=f"the runner: {type(e).__name__}: {e}")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", default="0:100")
    ap.add_argument("--target", choices=TARGETS, action="append")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--out", type=Path, default=Path("build/fuzz"))
    ap.add_argument("--shvm")
    ap.add_argument("--rejections", action="store_true")
    ap.add_argument("--kind", choices=list(KINDS), default="programs")
    opts = ap.parse_args()
    require_oracle("tests/fuzz/fuzz.py")
    targets = opts.target or TARGETS
    shvm = opts.shvm or subprocess.run([sys.executable, str(ROOT / "runtime/vm/build.py")], capture_output=True, text=True,
                                       check=True).stdout.split()[-1]
    opts.out.mkdir(parents=True, exist_ok=True)
    began = time.time()
    rejected: Counter[str] = Counter()
    signatures: Counter[str] = Counter()
    programs = units = failing = 0
    with tempfile.TemporaryDirectory() as work, \
            ProcessPoolExecutor(opts.jobs, mp_context=multiprocessing.get_context("spawn")) as pool:
        jobs = [pool.submit(one, (s, targets, str(Path(shvm).resolve()), work, opts.kind)) for s in seeds(opts.seeds)]
        for done in as_completed(jobs):
            seed, r = done.result()
            programs += 1
            units += r.units
            rejected.update(r.rejected)
            if r.note:
                print(f"seed {seed}: {r.note}", flush=True)
            if r.faults:
                failing += 1
                (opts.out / f"{seed}.py").write_text(r.source)
                if r.vm_source:
                    (opts.out / f"{seed}-vm.py").write_text(r.vm_source)
                (opts.out / f"{seed}.txt").write_text("\n\n".join(f"{f.signature()} [{f.unit}]\n{f.text}" for f in r.faults) + "\n")
                for f in r.faults:
                    signatures[f.signature()] += 1
                    print(f"seed {seed}: {f.target} {f.kind} [{f.unit}] {f.text[:300]}", flush=True)
    if opts.rejections:
        for text, n in rejected.most_common(50):
            print(f"{n:5} {text}")
    print()
    for text, n in signatures.most_common():
        print(f"{n:5} {text}")
    print(f"{programs} programs, {units} units, {failing} programs with faults, {time.time() - began:.0f} s")
    return 1 if failing else 0


if __name__ == "__main__":
    raise SystemExit(main())
