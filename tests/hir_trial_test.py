# SPDX-License-Identifier: MIT
"""TRIAL (docs/design/hir-check.md): the HIR of programs whose bodies Hir_check checks, from the HIR before its types, is the one
that Check gives from the syntax tree, or the error is (its place and text).

    dune build ./compiler/ocaml/tests/hir_trial
    python tests/hir_trial_test.py [DIR_OR_FILE...] [--shard I/N]     # default: tests/cases tests/rejects tests/infer tests/modules
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXE = ROOT / "_build/default/compiler/ocaml/tests/hir_trial/hir_trial.exe"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="*", default=["tests/cases", "tests/rejects", "tests/infer", "tests/modules"])
    ap.add_argument("--shard", default="1/1")
    args = ap.parse_args()
    shard, shards = map(int, args.shard.split("/"))
    sources = [q for p in args.paths for q in (sorted(Path(p).rglob("*.py")) if Path(p).is_dir() else [Path(p)])][shard - 1::shards]
    jobs = os.cpu_count() or 2
    names: Counter[str] = Counter()
    seconds = {"tree": 0.0, "hir": 0.0}
    with tempfile.TemporaryDirectory() as tmp:
        def run(how: str, part: int) -> str:
            listed = Path(tmp) / f"{how}.{part}"
            listed.write_text("".join(f"{s} {tmp}/{how}-{i}\n" for i, s in enumerate(sources) if i % jobs == part))
            r = subprocess.run([EXE, how, listed], capture_output=True, text=True, cwd=ROOT)
            if r.returncode:
                print(f"FAIL {how}: {r.stderr[-500:]}")
            return r.stdout
        with ThreadPoolExecutor(jobs) as pool:
            for how in seconds:
                before = os.times().children_user
                for out in pool.map(lambda part: run(how, part), range(jobs)):
                    for n, what in re.findall(r"^(?:differs|questions|names agreed|names made) *(\d+) ?(.*)$", out, re.M):
                        names["found otherwise" if what else "?"] += int(n)
                    for what, n in re.findall(r"^(questions|names agreed|names made) (\d+)$", out, re.M):
                        names[what] += int(n)
                seconds[how] = os.times().children_user - before
        bad = errors = 0
        for i, s in enumerate(sources):
            tree, hir = (Path(tmp) / f"tree-{i}", Path(tmp) / f"hir-{i}")
            if tree.exists():
                errors += tree.read_bytes()[:6] == b"error "
            if not tree.exists() or not hir.exists() or tree.read_bytes() != hir.read_bytes():
                bad += 1
                print(f"FAIL {s}")
    del names["?"]
    print(f"{len(sources)} programs, {errors} of them errors: {len(sources) - bad} the same, {bad} not; "
          f"user time {seconds['tree']:.0f} s from the tree, {seconds['hir']:.0f} s from the HIR")
    print(", ".join(f"{k} {v}" for k, v in sorted(names.items())))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
