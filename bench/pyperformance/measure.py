# SPDX-License-Identifier: MIT
"""Six programs of pyperformance on code without type hints: Snakehead beside PyPy and CPython.

    python bench/pyperformance/measure.py [--only NAME ...] [--runs 3] [--seconds 2] [--json FILE]
                                          [--engines NAME ...] [--tree DIR] [--before DIR]

The programs are https://github.com/python/pyperformance at a pinned commit, fetched into a cache
outside the repository (bench/fetch.py). Every engine runs them as they are, byte for byte. pyperf, which they import, is
the one beside this script: a loop that times each call and prints its result. Snakehead builds them with --mode=python; PyPy is
PYPY, or pypy3 on PATH; CPython is the interpreter that runs this script. Three of the programs print no result: check.py asks
their functions for one, in a program of its own that is not timed.

A figure is the milliseconds of one call, the fastest of all. A run is a process that calls the
program for --seconds, after a run of three calls that says how many fit; the engines take turns.
--before measures a second checkout of Snakehead in the same turns. A program that does not build,
fails or gives another result than CPython has a word in the table and the reason below it.
`no-bigint` is Snakehead with int = "native" (ints of 64 bits that wrap), `VM with JIT` and `VM` the register VM.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "bench"))
import fetch  # noqa: E402
import originals  # noqa: E402

OUT = ROOT / "build" / "pyperformance"
URL = "https://github.com/python/pyperformance"
COMMIT = "2ab96f98f98274d07ebfdfd66e4f021723179706"
PROGRAMS = ("richards", "nqueens", "fannkuch", "nbody", "chaos", "deltablue")
CHECKED = ("nqueens", "nbody", "chaos")   # by check.py: they print no result
HERE = Path(__file__).resolve().parent
ENGINES = ["Snakehead", "before", "no-bigint", "VM with JIT", "VM", "PyPy", "CPython"]
LINE = re.compile(r"^(\d+\.\d{9}) (.*)$", re.M)
TIMEOUT = 300


class Failed(Exception):
    """A word for the table, and the reason."""

    def __init__(self, word: str, why: str) -> None:
        super().__init__(word)
        self.word = word
        self.why = why


def run(cmd: list[str], word: str, engine: str = "") -> str:
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, errors="replace", cwd=ROOT, timeout=TIMEOUT, env=fetch.environment(engine))
    except subprocess.TimeoutExpired:
        raise Failed("too slow", f"more than {TIMEOUT} s") from None
    if r.returncode != 0:
        lines = [x for x in (r.stdout + r.stderr).splitlines() if x.strip()]
        why = next((x for x in lines if "error:" in x), lines[-1] if lines else f"exit status {r.returncode}")
        raise Failed(word, why.strip().replace(str(ROOT) + os.sep, ""))
    return r.stdout


def original(name: str) -> Path:
    return fetch.checkout(URL, COMMIT) / "pyperformance/data-files/benchmarks" / f"bm_{name}" / "run_benchmark.py"


def source(name: str) -> Path:
    """A program that every engine runs, the original byte for byte, beside our pyperf.py; or check.py beside the programs it asks."""
    where = OUT / "source" / name
    shutil.rmtree(where, ignore_errors=True)
    where.mkdir(parents=True)
    shutil.copyfile(HERE / "pyperf.py", where / "pyperf.py")
    if name == "check":
        for n in CHECKED:
            shutil.copyfile(original(n), where / f"{n}.py")
        shutil.copyfile(HERE / "check.py", where / "check.py")
        return where / "check.py"
    shutil.copyfile(original(name), where / "run_benchmark.py")
    return where / "run_benchmark.py"


def call(command: list[str], count: int, engine: str = "") -> tuple[list[float], list[str]]:
    """The milliseconds and the results of each call, in a process of their own."""
    found = LINE.findall(run([*command, "--values", str(count)], "fails", engine))
    if len(found) != count:
        raise Failed("fails", "it printed no times")
    return [float(s) * 1000 for s, _ in found], [r for _, r in found]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", nargs="+", metavar="NAME", choices=PROGRAMS, default=list(PROGRAMS))
    ap.add_argument("--engines", nargs="+", metavar="NAME", choices=ENGINES, default=ENGINES)
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--seconds", type=float, default=2, help="of a run's calls (default 2)")
    ap.add_argument("--json", type=Path, help="also write the figures here")
    ap.add_argument("--tree", type=Path, default=ROOT, help="the checkout of Snakehead to measure (default: this one)")
    ap.add_argument("--before", type=Path, help="another checkout, measured in the same turns")
    a = ap.parse_args()
    originals.check("bench/pyperformance/")
    engines = [e for e in a.engines if (e != "before" or a.before) and (e != "PyPy" or fetch.pypy())]
    trees = {e: a.before if e == "before" else a.tree for e in engines if e in fetch.WAYS}
    builds = {e: fetch.Snakehead(t, e) for e, t in trees.items()}
    cells = [(n, e) for n in a.only for e in engines]
    checks = ["check"] if set(a.only) & set(CHECKED) else []
    failed: dict[tuple[str, str], Failed] = {}
    commands: dict[tuple[str, str], list[str]] = {}
    best: dict[tuple[str, str], float] = {}
    sources = {n: source(n) for n in [*a.only, *checks]}

    def prepare(cell: tuple[str, str]) -> None:
        name, engine = cell
        if engine in builds:
            out = OUT / engine.lower().replace(" ", "-") / name
            try:
                run(builds[engine].build(sources[name], out, "--mode=python"), "does not build")
                commands[cell] = builds[engine].command(sources[name], out)
            except Failed as problem:
                failed[cell] = problem
        else:
            commands[cell] = [(fetch.pypy() or "") if engine == "PyPy" else sys.executable, "-B", str(sources[name])]

    with ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
        list(pool.map(prepare, [*cells, *((c, e) for c in checks for e in engines)]))
    wrong = {}   # engine: why check.py's answers are not CPython's
    for c in checks:
        picture = OUT / "check.ppm"
        answers = {}
        for e in ["", *engines]:   # ("": this script's CPython)
            if e and ("check", e) in failed:
                wrong[e] = failed.pop(("check", e))
                continue
            try:
                out = run([*(commands["check", e] if e else [sys.executable, "-B", str(sources[c])]), str(picture)], "fails", e)
                answers[e] = (out, picture.read_bytes())
                if answers[e] != answers[""]:
                    raise Failed("wrong result", "check.py's answers are not CPython's")
            except Failed as problem:
                wrong[e] = problem
    for n in a.only:
        expected = call([sys.executable, "-B", str(sources[n])], 3)[1]
        for e in engines:
            if n in CHECKED and e in wrong:
                failed.setdefault((n, e), wrong[e])
            if (n, e) in failed:
                continue
            try:
                times, results = call(commands[n, e], 3, e)
                if results != expected:
                    raise Failed("needs big ints" if e == "no-bigint" else "wrong result", f"{results}, not {expected}")
                best[n, e] = min(times)
            except Failed as problem:
                failed[n, e] = problem
    for _ in range(a.runs):
        for c in cells:
            if c not in failed:
                best[c] = min([best[c], *call(commands[c], max(3, int(a.seconds * 1000 / best[c])), c[1])[0]])

    for e in ("Snakehead", "before"):
        if e in trees:
            print(f"{e}: {fetch.version(trees[e])}. ", end="")
    print(f"{fetch.machine()}. pyperformance {COMMIT[:12]}. Milliseconds a call, the fastest.\n")
    ratios = [("Snakehead", other) for other in ("PyPy", "before") if {"Snakehead", other} <= set(engines)]
    head = ["program", *engines, *(f"{x} / {y}" for x, y in ratios)]
    print("| " + " | ".join(head) + " |\n|---" + "|---:" * (len(head) - 1) + "|")
    for n in a.only:
        row = [n, *(f"{best[n, e]:.2f}" if (n, e) not in failed else failed[n, e].word for e in engines)]
        row += [f"{best[n, x] / best[n, y]:.2f}" if (n, x) not in failed and (n, y) not in failed else "" for x, y in ratios]
        print("| " + " | ".join(row) + " |")
    for x, y in ratios:
        logs = [math.log(best[n, x] / best[n, y]) for n in a.only if (n, x) not in failed and (n, y) not in failed]
        if logs:
            print(f"\n{x} / {y}, geometric mean of {len(logs)} programs: {math.exp(sum(logs) / len(logs)):.2f}")
    for (n, e), f in failed.items():
        print(f"\n{n}, {e}: {f.word}: {f.why}")
    if a.json:
        a.json.write_text(json.dumps({
            "machine": fetch.machine(), "versions": {e: fetch.version(t) for e, t in trees.items()}, "commit": COMMIT,
            "ms": {n: {e: best[n, e] for e in engines if (n, e) not in failed} for n in a.only},
            "failed": {n: {e: failed[n, e].why for e in engines if (n, e) in failed} for n in a.only},
        }, indent=1) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
