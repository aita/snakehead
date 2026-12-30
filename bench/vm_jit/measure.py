# SPDX-License-Identifier: MIT
"""The VM's JIT against its interpreter, the compiled C++ path and CPython 3.14 with and without
its own JIT (docs/design/jit.md).

    python bench/vm_jit/measure.py --interp SHVM --jit SHVM --snakehead EXE [--runs 5] [--no-cpp]

--interp: a shvm built without the JIT (runtime/vm/build.py --no-jit); --jit: one built with it. The
CPython is the one that runs this script. Each program is compiled once and run --runs times by
each engine, the engines taking turns; every output must equal the interpreter's. Prints Markdown:
the fastest and (the median) of the program's own times, in milliseconds, and the interpreter's fastest over
the JIT's: a shared machine's noise only ever adds.
"""
from __future__ import annotations

import argparse
import os
import pathlib
import re
import statistics
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
LANGS = ROOT / "tools" / "bench_drafts" / "langs" / "snakehead"
PROGRAMS = [(HERE / "typed.py", ["1"]), (HERE / "exits.py", ["1"]), (HERE / "excs.py", ["1"]), (HERE / "mixed.py", ["1"]), (HERE / "dyn.py", ["1"]), (LANGS / "nbody.py", ["100000"]),
            (LANGS / "bintrees.py", ["13"]), (ROOT / "tests" / "corpus" / "aobench.py", ["48", "1"])]
TIME = re.compile(r"^(?:part (\w+)|render|step|time): ([\d.]+) s$", re.M)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--interp", required=True)
    ap.add_argument("--jit", required=True)
    ap.add_argument("--snakehead", required=True)
    ap.add_argument("--runs", type=int, default=5)
    ap.add_argument("--no-cpp", action="store_true")
    ap.add_argument("--no-python", action="store_true")
    ap.add_argument("--opt", action="append", default=[], metavar="SPEC",
                    help="also the --jit VM with its optimising tier on (SNAKEHEAD_VM_OPT=SPEC, 1000 say; docs/design/opt-jit.md), and the loops of loops.py and "
                    "loops_dyn.py; the ratio is then the JIT's time over the first one's")
    ap.add_argument("--scale", default="1", help="typed.py's, dyn.py's and the loops' argument")
    ap.add_argument("--only", default="")
    ap.add_argument("-o", "--out", type=pathlib.Path, default=ROOT / "build" / "vm_jit")
    a = ap.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, PYTHONPATH=str(ROOT / "cpython-compat"))
    rows: dict[str, dict[str, list[float]]] = {}
    programs = [(p, [a.scale] if p.stem in ("typed", "dyn") else args) for p, args in PROGRAMS]
    if a.opt:
        programs += [(HERE / "loops.py", [a.scale]), (HERE / "loops_dyn.py", [a.scale]),
                     (HERE / "calls.py", [a.scale]), (HERE / "calls_dyn.py", [a.scale]), (HERE / "ways.py", [a.scale])]
    for src, args in programs:
        if a.only and src.stem not in a.only.split(","):
            continue
        image = a.out / (src.stem + ".shbc")
        subprocess.run([a.snakehead, "vm", str(src), "-o", str(image)], check=True, capture_output=True)
        engines: dict[str, tuple[list[str], dict[str, str]]] = {
            "interpreter": ([a.interp, str(image)], env), "JIT": ([a.jit, str(image)], env)}
        for spec in a.opt:
            engines[f"opt {spec}"] = ([a.jit, str(image)], dict(env, SNAKEHEAD_VM_OPT=spec))
        if not a.no_cpp:
            built = a.out / ("cpp_" + src.stem)
            subprocess.run([a.snakehead, "build", str(src), "--cc", "clang", "--release", "--no-debug", "-o", str(built)],
                           check=True, capture_output=True, cwd=ROOT)
            engines["C++"] = ([str(next(built.glob(f"*-release/{src.stem}.exe")))], env)
        if not a.no_python:
            engines["CPython"] = ([sys.executable, str(src)], dict(env, PYTHON_JIT="0"))
            engines["CPython JIT"] = ([sys.executable, str(src)], dict(env, PYTHON_JIT="1"))
        want = None
        for _ in range(a.runs):
            for name, (cmd, e) in engines.items():
                r = subprocess.run([*cmd, *args], capture_output=True, text=True, env=e, timeout=600)
                if r.returncode != 0 or (want is not None and r.stdout != want):
                    print(f"{src.stem}, {name}: exit {r.returncode}, output {'differs' if r.returncode == 0 else r.stderr[-300:]}")
                    return 1
                want = r.stdout
                for m in TIME.finditer(r.stderr):
                    label = m.group(1) or src.stem
                    rows.setdefault(label, {}).setdefault(name, []).append(float(m.group(2)) * 1000)
    names = [n for n in ("interpreter", "JIT", *(f"opt {s}" for s in a.opt), "C++", "CPython", "CPython JIT") if any(n in r for r in rows.values())]
    over, under = ("JIT", f"opt {a.opt[0]}") if a.opt else ("interpreter", "JIT")
    print("| ms | " + " | ".join(names) + f" | {over} / {under} |")
    print("|---" * (len(names) + 2) + "|")
    ratios = []
    for label, r in rows.items():
        med = {n: min(r[n]) for n in names}
        ratios.append(med[over] / med[under])
        print(f"| {label} | " + " | ".join(f"{med[n]:.1f} ({statistics.median(r[n]):.1f})" for n in names) + f" | {ratios[-1]:.2f} |")
    print(f"\ngeometric mean of {over} / {under}: {statistics.geometric_mean(ratios):.2f}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
