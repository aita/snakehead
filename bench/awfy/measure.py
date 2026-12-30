# SPDX-License-Identifier: MIT
"""are-we-fast-yet on code without type hints: Snakehead beside PyPy, CPython and other languages.

    python bench/awfy/measure.py [--only NAME ...] [--runs 1] [--seconds 1.5] [--json FILE]
                                 [--engines NAME ...] [--tree DIR] [--before DIR]

The 14 programs are https://github.com/smarr/are-we-fast-yet at a pinned commit, fetched into a cache
outside the repository (bench/fetch.py). Snakehead builds copies of the Python files with two
changes: the line `# snakehead: dynamic` on top, and in run.py an import of the program in place of
`__import__(name)`. Every other engine runs the files as they are: PyPy (PYPY, or pypy3 on PATH),
CPython (the interpreter that runs this script), node, java, C++ (clang++ -O3 -flto) and ruby, those
the machine has. node, java, C++ and ruby run the suite's own programs in those languages.

A figure is the milliseconds of one iteration, as the suite's harness times it: the fastest of all.
An engine runs a program once, then in a new process as often as fits in --seconds, 30 times at most,
and one with a JIT 10 times at least, since it warms up there. --runs does the second part again, the
engines taking turns. The inner counts make an iteration 50 to 300 ms under PyPy (CD and Havlak take
longer: they check no smaller count but tiny ones), and are ones whose result the programs check. A
program that does not build, fails or gives a wrong result has a word in the table and the reason
below it. --before measures a second checkout of Snakehead in the same turns.

Snakehead runs in more ways, each an engine of its own: `typed`, the program with type hints (typed.py),
where there is one; `no-bigint`, without hints and with --no-bigint, whose ints are 64 bits and wrap, so a
program that computes with larger ones "needs big ints"; `typed no-bigint`, both; `typed before`, the typed
program in --before; `VM with JIT` and `VM`, the register VM with and without its JIT. The slow ones run a
program once where an iteration is longer than --seconds.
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
import typed  # noqa: E402

OUT = ROOT / "build" / "awfy"
URL = "https://github.com/smarr/are-we-fast-yet"
COMMIT = "18be3568b637d26f84fb6b2d2aa108436cd7cfb9"
# program: its inner count
PROGRAMS = {
    "Richards": 50, "DeltaBlue": 6000, "Json": 60, "CD": 100, "Havlak": 15, "Bounce": 3000, "List": 300, "Permute": 300,
    "Queens": 600, "Sieve": 2000, "Storage": 200, "Towers": 150, "Mandelbrot": 500, "NBody": 250000,
}
JITS = ("PyPy", "node", "java", "VM with JIT")
ENGINES = ["Snakehead", "before", "typed", "typed before", "no-bigint", "typed no-bigint", "VM with JIT", "VM",
           "PyPy", "CPython", "node", "java", "C++", "ruby"]
RATIOS = [("Snakehead", "PyPy"), ("Snakehead", "node"), ("Snakehead", "typed"), ("typed", "C++"),
          ("typed no-bigint", "C++"), ("typed no-bigint", "typed"), ("no-bigint", "Snakehead"), ("Snakehead", "before"), ("typed", "typed before")]
RUNTIME = re.compile(r"^\w+: iterations=1 runtime: (\d+)us$", re.M)
LOAD = '    module = __import__(name.lower())\n    return getattr(module, name)\n'
TIMEOUT = 300


class Failed(Exception):
    """A word for the table, and the reason."""

    def __init__(self, word: str, why: str) -> None:
        super().__init__(word)
        self.word = word
        self.why = why


def run(cmd: list[str], word: str, cwd: Path | None = None, engine: str = "") -> str:
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, errors="replace", cwd=cwd, timeout=TIMEOUT, env=fetch.environment(engine))
    except subprocess.TimeoutExpired:
        raise Failed("too slow", f"more than {TIMEOUT} s") from None
    except FileNotFoundError:
        sys.exit(f"{cmd[0]}: not found")
    if r.returncode != 0:
        lines = [x for x in (r.stdout + r.stderr).splitlines() if x.strip()]
        why = next((x for x in lines if "error:" in x), lines[-1] if lines else f"exit status {r.returncode}")
        if any("Benchmark failed with incorrect result" in x for x in lines):
            word = "needs big ints" if engine.endswith("no-bigint") else "wrong result"
        raise Failed(word, why.strip().replace(str(ROOT) + os.sep, ""))
    return r.stdout


def python_files() -> Path:
    return fetch.checkout(URL, COMMIT) / "benchmarks" / "Python"


class Suite:
    def __init__(self, snakehead: dict[str, fetch.Snakehead]) -> None:
        self.at = python_files().parent
        self.snakehead = snakehead

    def have(self, engine: str) -> bool:
        if engine in fetch.WAYS:
            return engine in self.snakehead
        tools = {"node": ["node"], "java": ["java", "javac"], "C++": ["clang++"], "ruby": ["ruby"]}
        return fetch.pypy() is not None if engine == "PyPy" else all(shutil.which(t) for t in tools.get(engine, []))

    def dynamic_copy(self, name: str, engine: str) -> Path:
        """The Python files as Snakehead builds them, for one program."""
        source = self.at / "Python"
        copy = OUT / "source" / engine / name
        shutil.rmtree(copy, ignore_errors=True)
        if engine.startswith("typed"):
            typed.write(name, source, copy)
            return copy / "harness.py"
        for path in source.rglob("*.py"):
            text = path.read_text(encoding="utf-8")
            if path == source / "run.py":
                if text.count(LOAD) != 1:
                    raise SystemExit("run.py does not load the program as this script expects")
                text = text.replace(LOAD, f"    from {name.lower()} import {name}\n\n    return {name}\n")
            to = copy / path.relative_to(source)
            to.parent.mkdir(parents=True, exist_ok=True)
            to.write_text("# snakehead: dynamic\n" + text, encoding="utf-8")
        return copy / "harness.py"

    def build(self, engine: str, name: str) -> list[str]:
        """The command that runs the program on the engine: its iterations and inner count come after it."""
        if engine in self.snakehead:
            if engine.startswith("typed") and name not in typed.programs():
                raise Failed("", "")
            out, source = OUT / engine.lower().replace(" ", "-") / name, self.dynamic_copy(name, engine)
            run(self.snakehead[engine].build(source, out), "does not build", ROOT)
            return [*self.snakehead[engine].command(source, out), name]
        if engine in ("PyPy", "CPython"):
            return [(fetch.pypy() or "") if engine == "PyPy" else sys.executable, "-B", str(self.at / "Python" / "harness.py"), name]
        if engine == "node":
            return ["node", str(self.at / "JavaScript" / "harness.js"), name]
        if engine == "ruby":
            return ["ruby", str(self.at / "Ruby" / "harness.rb"), name]
        return [*self.shared(engine), name]

    def shared(self, engine: str) -> list[str]:
        """java's and C++'s one build of all programs."""
        if engine == "java":
            out = OUT / "java"
            if not (out / "Harness.class").exists():
                run(["javac", "-nowarn", "-d", str(out), *map(str, sorted((self.at / "Java" / "src").rglob("*.java")))], "does not build")
            return ["java", "-cp", str(out), "Harness"]
        exe = OUT / "cpp" / "harness"
        if not exe.exists():
            exe.parent.mkdir(parents=True, exist_ok=True)
            run(["clang++", "-O3", "-flto", "-march=native", "-ffp-contract=off", "-std=c++17",
                 *map(str, sorted((self.at / "C++" / "src").rglob("*.cpp"))), "-o", str(exe)], "does not build")
        return [str(exe)]


def times(command: list[str], name: str, iterations: int, engine: str) -> list[float]:
    """The milliseconds of each iteration, in a process of their own."""
    out = run([*command, str(iterations), str(PROGRAMS[name])], "fails", engine=engine)
    found = [int(us) / 1000 for us in RUNTIME.findall(out)]
    if len(found) != iterations:
        raise Failed("fails", "it printed no times")
    return found


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", nargs="+", metavar="NAME", choices=list(PROGRAMS), default=list(PROGRAMS))
    ap.add_argument("--engines", nargs="+", metavar="NAME", choices=ENGINES, default=ENGINES)
    ap.add_argument("--runs", type=int, default=1)
    ap.add_argument("--seconds", type=float, default=1.5, help="of a run's iterations, after the first (default 1.5)")
    ap.add_argument("--json", type=Path, help="also write the figures here")
    ap.add_argument("--tree", type=Path, default=ROOT, help="the checkout of Snakehead to measure (default: this one)")
    ap.add_argument("--before", type=Path, help="another checkout, measured in the same turns")
    a = ap.parse_args()
    trees = {e: a.before if e.endswith("before") else a.tree for e in a.engines if e in fetch.WAYS and (not e.endswith("before") or a.before)}
    snakehead = {e: fetch.Snakehead(t, e) for e, t in trees.items()}
    suite = Suite(snakehead)
    engines = [e for e in a.engines if suite.have(e)]
    cells = [(n, e) for n in a.only for e in engines]
    failed: dict[tuple[str, str], Failed] = {}
    commands: dict[tuple[str, str], list[str]] = {}
    best: dict[tuple[str, str], float] = {}

    def prepare(cell: tuple[str, str]) -> None:
        try:
            commands[cell] = suite.build(cell[1], cell[0])
        except Failed as problem:
            failed[cell] = problem

    first = {e: next(c for c in cells if c[1] == e) for e in engines}   # (what an engine's programs share is built once)
    for c in first.values():
        prepare(c)
    with ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
        list(pool.map(prepare, [c for c in cells if c not in first.values()]))
    for turn in range(a.runs + 1):
        for c in cells:
            if c in failed:
                continue
            fits = int(a.seconds * 1000 / best[c]) if c in best else 1
            count = 1 if turn == 0 else min(30, max(fits, 10 if c[1] in JITS else 1))
            if turn == 1 and fits == 0 and count == 1:
                continue   # (slow enough that once is the figure)
            try:
                best[c] = min([best.get(c, math.inf), *times(commands[c], c[0], count, c[1])])
            except Failed as problem:
                failed[c] = problem
                best.pop(c, None)

    memory = {n: {e: fetch.peak_memory([*commands[n, e], "5", str(PROGRAMS[n])], e) for e in engines if (n, e) in best} for n in a.only}

    for e in ("Snakehead", "before"):
        if e in trees:
            print(f"{e}: {fetch.version(trees[e])}. ", end="")
    print(f"{fetch.machine()}. are-we-fast-yet {COMMIT[:12]}. Milliseconds an iteration, the fastest.\n")
    head = ["program", "inner", *engines]
    ratios = [(x, y) for x, y in RATIOS if {x, y} <= set(engines)]
    head += [f"{x} / {y}" for x, y in ratios]
    print("| " + " | ".join(head) + " |\n|---" + "|---:" * (len(head) - 1) + "|")
    for n in a.only:
        row = [n, str(PROGRAMS[n]), *(f"{best[n, e]:.1f}" if (n, e) in best else failed[n, e].word for e in engines)]
        row += [f"{best[n, x] / best[n, y]:.2f}" if (n, x) in best and (n, y) in best else "" for x, y in ratios]
        print("| " + " | ".join(row) + " |")
    for x, y in ratios:
        logs = [math.log(best[n, x] / best[n, y]) for n in a.only if (n, x) in best and (n, y) in best]
        if logs:
            print(f"\n{x} / {y}, geometric mean of {len(logs)} programs: {math.exp(sum(logs) / len(logs)):.2f}")
    print("\nThe most memory of a process of five iterations, MB:\n\n| program | " + " | ".join(engines) + " |\n|---" + "|---:" * len(engines) + "|")
    for n in a.only:
        print(f"| {n} | " + " | ".join(f"{m:.1f}" if (m := memory[n].get(e)) is not None else "" for e in engines) + " |")
    for (n, e), f in failed.items():
        if f.word:
            print(f"\n{n}, {e}: {f.word}: {f.why}")
    if a.json:
        a.json.write_text(json.dumps({
            "machine": fetch.machine(), "versions": {e: fetch.version(t) for e, t in trees.items()}, "commit": COMMIT,
            "ms": {n: {e: best[n, e] for e in engines if (n, e) in best} for n in a.only},
            "memory": memory,
        "failed": {n: {e: failed[n, e].why for e in engines if (n, e) in failed} for n in a.only},
        }, indent=1) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
