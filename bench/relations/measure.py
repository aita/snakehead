# SPDX-License-Identifier: MIT
"""What relations between values change (docs/design/relations.md, "Measurements"): the parts of
bench/relations/index.py built (release, clang) by this compiler and by another one, their medians
side by side, and the time of `snakehead check` on some programs with each.

    python bench/relations/measure.py --old PATH [--new PATH] [--runs N] [--scale N]
"""
from __future__ import annotations

import argparse
import re
import statistics
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / "bench"))
import originals  # noqa: E402
OUT = ROOT / "build" / "bench" / "relations"
CHECKED = ["compiler/python/print_cpp.py", "tests/cases/std_itertools.py", "bench/relations/index.py", "tests/corpus/aobench.py"]


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--old", type=Path, required=True)
    ap.add_argument("--new", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--runs", type=int, default=9)
    ap.add_argument("--scale", type=int, default=4)
    args = ap.parse_args()
    originals.check("bench/relations/")
    source = ROOT / "bench" / "relations" / "index.py"
    compilers = {"old": args.old, "new": args.new}
    exes = {}
    for name, compiler in compilers.items():
        out = OUT / name
        r = subprocess.run([str(compiler), "build", "--release", '--config=profile.release.debug="none"', "-X", f"runtime={str(ROOT / "runtime")}", "--build-dir", str(out), str(source)],
                           capture_output=True, text=True)
        if r.returncode != 0:
            print(r.stderr)
            return 1
        exes[name] = next(p for p in out.rglob("index*") if p.is_file() and p.suffix in ("", ".exe") and p.parent.parent == out)
    times: dict[str, dict[str, list[float]]] = {"old": {}, "new": {}}
    outputs = set()
    for _ in range(args.runs):
        for name, exe in exes.items():
            r = subprocess.run([str(exe), str(args.scale)], capture_output=True, text=True, check=True)
            outputs.add(r.stdout)
            for part, s in re.findall(r"^(\w+): ([\d.]+) s$", r.stderr, re.M):
                times[name].setdefault(part, []).append(float(s))
    if len(outputs) != 1:
        print("the outputs differ")
        return 1
    print("| part | old, ms | new, ms | new / old |\n|---|---|---|---|")
    total = {"old": 0.0, "new": 0.0}
    for part in times["old"]:
        a, b = (statistics.median(times[n][part]) for n in ("old", "new"))
        total["old"] += a
        total["new"] += b
        print(f"| {part} | {a * 1000:.1f} | {b * 1000:.1f} | {b / a:.2f} |")
    print(f"| total | {total['old'] * 1000:.1f} | {total['new'] * 1000:.1f} | {total['new'] / total['old']:.2f} |")
    print("\n| `snakehead check` of | old, ms | new, ms |\n|---|---|---|")
    for f in CHECKED:
        cells = []
        for compiler in compilers.values():
            runs = []
            for _ in range(args.runs):
                t = time.perf_counter()
                subprocess.run([str(compiler), "check", "-X", "no-ast-compare", str(ROOT / f)], capture_output=True, check=True)
                runs.append(time.perf_counter() - t)
            cells.append(f"{statistics.median(runs) * 1000:.0f}")
        print(f"| {f} | {' | '.join(cells)} |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
