# SPDX-License-Identifier: MIT
"""are-we-fast-yet and pyperformance by MIR's JIT, by Snakehead's C++, by PyPy and by LuaJIT (docs/design/mir-bench.md, sections 5 and 12).

    python3.14 bench/vm_jit/rivals.py --shvm SHVM --snakehead EXE [--aot DIR] [--sets awfy pyperformance] [--runs 3] [--seconds 1] [--only NAME ...] [--json FILE]

By turns, each run filling --seconds; the fastest iteration of all, and the median of the runs' second halves, in milliseconds. "hints": the
Python version with types, for which the others run the one without. The harness of are-we-fast-yet checks each result.

--aot is a checkout of Snakehead (it may be this one): its compiler makes a program of each by way of C++, in the release profile. "by hand" is
are-we-fast-yet's own C++ (clang++ -O3). LuaJIT has no pyperformance."""

from __future__ import annotations

import argparse
import json
import math
import os
import shutil
import statistics
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import mir

WAYS = ["JIT", "MIR", "MIR, hints", "C++", "C++, hints", "by hand", "PyPy", "LuaJIT"]
RATIOS = [("PyPy", "MIR"), ("LuaJIT", "MIR"), ("PyPy", "MIR, hints"), ("LuaJIT", "MIR, hints"), ("C++", "MIR"), ("C++, hints", "MIR, hints"), ("by hand", "MIR")]
Way = tuple[list[str], Path, dict[str, str]]


def awfy(b: mir.Bench, aot: dict[str, mir.fetch.Snakehead], name: str) -> dict[str, Way]:
    """How each engine runs a program: the command, but for the number of iterations; where; its environment."""
    inner = str(b.awfy.PROGRAMS[name])
    source, image, _ = b.prepare("awfy", name)
    at, env, on = source.parent, dict(os.environ), {**os.environ, **mir.WAYS["MIR"]}
    ways = {"JIT": ([b.shvm, str(image), name], at, env), "MIR": ([b.shvm, str(image), name], at, on)}
    typed = name in b.names("typed")
    if typed:
        try:
            ways["MIR, hints"] = ([b.shvm, str(b.prepare("typed", name)[1]), name], at, on)
        except mir.Failed as problem:
            print(f"{name}, with hints: {problem}", flush=True)
    if aot:
        engines = {"C++": "Snakehead", **({"C++, hints": "typed"} if typed else {}), "by hand": "C++"}
        suite = b.awfy.Suite(aot)
        for w, e in engines.items():
            try:
                ways[w] = (suite.build(e, name), at, env)
            except b.awfy.Failed as problem:
                print(f"{name}, {w}: {problem.word}: {problem.why}", flush=True)
    ways["PyPy"] = ([mir.fetch.pypy() or "pypy3", "-B", str(source), name], at, env)
    if shutil.which("luajit"):
        ways["LuaJIT"] = (["luajit", "harness.lua", name.lower()], at.parent / "Lua", env)
    return ways


def pyperformance(b: mir.Bench, aot: dict[str, mir.fetch.Snakehead], name: str) -> dict[str, Way]:
    source, image, _ = b.prepare("pyperformance", name)
    at, env = source.parent, dict(os.environ)
    ways = {"JIT": ([b.shvm, str(image), "--values"], at, env), "MIR": ([b.shvm, str(image), "--values"], at, {**env, **mir.WAYS["MIR"]})}
    if aot:
        way, out = aot["Snakehead"], b.pyperformance.OUT / "snakehead" / name
        b.pyperformance.run(way.build(source, out, "--mode=python"), "does not build")
        ways["C++"] = ([*way.command(source, out), "--values"], at, env)
    ways["PyPy"] = ([mir.fetch.pypy() or "pypy3", "-B", str(source), "--values"], at, env)
    return ways


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--shvm", required=True)
    ap.add_argument("--snakehead", required=True)
    ap.add_argument("--aot", type=Path)
    ap.add_argument("--sets", nargs="*", default=["awfy"], choices=["awfy", "pyperformance"])
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--seconds", type=float, default=1)
    ap.add_argument("--only", nargs="*")
    ap.add_argument("--json", type=Path)
    a = ap.parse_args()
    b = mir.Bench(str(Path(a.shvm).resolve()), str(Path(a.snakehead).resolve()))
    kept: dict[str, dict[str, dict[str, tuple[float, float]]]] = {}
    if a.aot:
        print(f"C++ by Snakehead {mir.fetch.version(a.aot)}")
    print(f"MIR by Snakehead {mir.fetch.version(mir.ROOT)}; {mir.fetch.machine()}")
    aot = {e: mir.fetch.Snakehead(a.aot, e) for e in ["Snakehead", "typed"]} if a.aot else {}
    for kind in a.sets:
        suite, prepare = (b.awfy, awfy) if kind == "awfy" else (b.pyperformance, pyperformance)
        names = [n for n in suite.PROGRAMS if not a.only or n in a.only]
        # (what one program is made of is made at once for the first, which may make what all share; the others four at a time)
        ready = {n: prepare(b, aot, n) for n in names[:1]}
        with ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
            ready.update(zip(names[1:], pool.map(lambda n: prepare(b, aot, n), names[1:])))
        shown = [w for w in WAYS if any(w in r for r in ready.values())]
        ratios = [(x, y) for x, y in RATIOS if x in shown and y in shown]
        print(f"\n### {kind}\n\n| | " + " | ".join([*shown, *(f"{x} / {y}" for x, y in ratios)]) + " |")
        print("|---" + "|---:" * (len(shown) + len(ratios)) + "|", flush=True)
        logs: dict[tuple[str, str], list[float]] = {}
        digits = 1 if kind == "awfy" else 3
        for name, ways in ready.items():

            def run(way: str, n: int) -> list[float]:
                command, cwd, env = ways[way]
                more = [str(n), str(b.awfy.PROGRAMS[name])] if kind == "awfy" else [str(n)]
                r = subprocess.run([*command, *more], capture_output=True, text=True, env=env, cwd=cwd, timeout=300)
                if r.returncode != 0:
                    raise SystemExit(f"{name}, {way}: {(r.stderr or r.stdout)[-300:]}")
                if kind == "awfy":
                    return [int(us) / 1e3 for us in b.awfy.RUNTIME.findall(r.stdout)]
                return [float(s) * 1e3 for s, _ in b.pyperformance.LINE.findall(r.stdout)]

            best: dict[str, float] = {}
            late: dict[str, list[float]] = {w: [] for w in ways}
            most = 400 if kind == "awfy" else 20000
            count = {w: max(6, min(most, int(a.seconds * 1000 / max(0.01, min(run(w, 4)))))) for w in ways}
            if kind != "awfy":  # (a call is short: what four of them take says nothing of an engine that is warm)
                count = {w: max(6, min(most, int(a.seconds * 1000 / max(0.01, min(run(w, count[w])))))) for w in ways}
            for _ in range(a.runs):
                for w in ways:
                    t = run(w, count[w])
                    best[w] = min(best.get(w, math.inf), *t)
                    late[w] += t[len(t) // 2 :]
            cells = [f"{best[w]:.{digits}f} ({statistics.median(late[w]):.{digits}f})" if w in best else "–" for w in shown]
            for x, y in ratios:
                if x in best and y in best:
                    logs.setdefault((x, y), []).append(math.log(best[x] / best[y]))
                    cells.append(f"{best[x] / best[y]:.2f}")
                else:
                    cells.append("–")
            print(f"| {name} | " + " | ".join(cells) + " |", flush=True)
            kept.setdefault(kind, {})[name] = {w: (best[w], statistics.median(late[w])) for w in best}
            if a.json:
                a.json.write_text(json.dumps(kept, indent=1) + "\n")
        print()
        for (x, y), some in logs.items():
            print(f"{x} / {y}, geometric mean of {len(some)}: {math.exp(sum(some) / len(some)):.2f}")


if __name__ == "__main__":
    main()
