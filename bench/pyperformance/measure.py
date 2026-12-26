# SPDX-License-Identifier: MIT
"""Six programs of pyperformance on code without type hints: Snakehead beside PyPy and CPython.

    python bench/pyperformance/measure.py [--only NAME ...] [--runs 3] [--seconds 2] [--json FILE]
                                          [--engines NAME ...] [--tree DIR] [--before DIR]

The programs are https://github.com/python/pyperformance at a pinned commit, fetched into a cache
outside the repository (bench/fetch.py). Every engine runs the same copy: what follows
`if __name__ == "__main__":`, which starts pyperf, is a loop that times each call and prints the
result, and `import pyperf` is `import time as pyperf`. Snakehead builds it with --dynamic; PyPy is
PYPY, or pypy3 on PATH; CPython is the interpreter that runs this script.

A figure is the milliseconds of one call, the fastest of all. A run is a process that calls the
program for --seconds, after a run of three calls that says how many fit; the engines take turns.
--before measures a second checkout of Snakehead in the same turns. A program that does not build,
fails or gives another result than CPython has a word in the table and the reason below it.
`no-bigint` is Snakehead with --no-bigint (ints of 64 bits that wrap), `VM with JIT` and `VM` the register VM.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "bench"))
import fetch  # noqa: E402

OUT = ROOT / "build" / "pyperformance"
URL = "https://github.com/python/pyperformance"
COMMIT = "2ab96f98f98274d07ebfdfd66e4f021723179706"
# program: what is prepared, and the call that is timed (as the program's own last lines have them)
PROGRAMS = {
    "richards": ("richard = Richards()", "richard.run(1)"),
    "nqueens": ("", "len(list(n_queens(8)))"),
    "fannkuch": ("", "fannkuch(DEFAULT_ARG)"),
    "nbody": ("offset_momentum(BODIES[DEFAULT_REFERENCE])", "nbody_call()"),
    "chaos": ("chaos = chaos_game()", "chaos_call(chaos)"),
    "deltablue": ("", "delta_blue(100)"),
}
MORE = {
    "nbody": """
def nbody_call():
    report_energy()
    advance(0.01, DEFAULT_ITERATIONS)
    return report_energy()
""",
    "chaos": """
def chaos_game():
    splines = [
@SPLINES@
    ]
    return Chaosgame(splines, DEFAULT_THICKNESS)


def chaos_call(chaos):
    chaos.create_image_chaos(DEFAULT_WIDTH, DEFAULT_HEIGHT, DEFAULT_ITERATIONS, None, DEFAULT_RNG_SEED)
    return random.random()
""",
}
LOOP = """
def main():
    import sys
    import time

    @PREPARE@
    for _ in range(int(sys.argv[1])):
        began = time.perf_counter()
        result = @CALL@
        print("%.9f %r" % (time.perf_counter() - began, result))


if __name__ == "__main__":
    main()
"""
ENGINES = ["Snakehead", "before", "no-bigint", "VM with JIT", "before, VM with JIT", "VM", "PyPy", "CPython"]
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


def source(name: str) -> Path:
    """The copy of a program that every engine runs."""
    text = (fetch.checkout(URL, COMMIT) / "pyperformance/data-files/benchmarks" / f"bm_{name}" / "run_benchmark.py").read_text(encoding="utf-8")
    body, main, _ = text.partition("\nif __name__ == ")
    if not main or body.count("\nimport pyperf\n") != 1:
        sys.exit(f"{name} is not as this script expects")
    more = MORE.get(name, "")
    if "@SPLINES@" in more:
        body, _, rest = body.partition("\ndef main(runner, args):\n    splines = [\n")
        more = more.replace("@SPLINES@", rest.partition("\n    ]\n")[0])
    if name == "nbody":
        body = body.partition("\ndef bench_nbody(")[0]
    prepare, call = PROGRAMS[name]
    path = OUT / "source" / name / f"{name}.py"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(body.replace("\nimport pyperf\n", "\nimport time as pyperf\n") + "\n" + more
                    + LOOP.replace("@PREPARE@", prepare or "pass").replace("@CALL@", call), encoding="utf-8")
    return path


def call(command: list[str], count: int, engine: str = "") -> tuple[list[float], list[str]]:
    """The milliseconds and the results of each call, in a process of their own."""
    found = LINE.findall(run([*command, str(count)], "fails", engine))
    if len(found) != count:
        raise Failed("fails", "it printed no times")
    return [float(s) * 1000 for s, _ in found], [r for _, r in found]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", nargs="+", metavar="NAME", choices=list(PROGRAMS), default=list(PROGRAMS))
    ap.add_argument("--engines", nargs="+", metavar="NAME", choices=ENGINES, default=ENGINES)
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--seconds", type=float, default=2, help="of a run's calls (default 2)")
    ap.add_argument("--json", type=Path, help="also write the figures here")
    ap.add_argument("--tree", type=Path, default=ROOT, help="the checkout of Snakehead to measure (default: this one)")
    ap.add_argument("--before", type=Path, help="another checkout, measured in the same turns")
    a = ap.parse_args()
    engines = [e for e in a.engines if (not e.startswith("before") or a.before) and (e != "PyPy" or fetch.pypy())]
    trees = {e: a.before if e.startswith("before") else a.tree for e in engines if e in fetch.WAYS}
    builds = {e: fetch.Snakehead(t, e) for e, t in trees.items()}
    cells = [(n, e) for n in a.only for e in engines]
    failed: dict[tuple[str, str], Failed] = {}
    commands: dict[tuple[str, str], list[str]] = {}
    best: dict[tuple[str, str], float] = {}
    sources = {n: source(n) for n in a.only}

    def prepare(cell: tuple[str, str]) -> None:
        name, engine = cell
        if engine in builds:
            out = OUT / engine.lower().replace(",", "").replace(" ", "-") / name
            try:
                run(builds[engine].build(sources[name], out, "--dynamic"), "does not build")
                commands[cell] = builds[engine].command(sources[name], out)
            except Failed as problem:
                failed[cell] = problem
        else:
            commands[cell] = [(fetch.pypy() or "") if engine == "PyPy" else sys.executable, "-B", str(sources[name])]

    with ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
        list(pool.map(prepare, cells))
    for n in a.only:
        expected = call([sys.executable, "-B", str(sources[n])], 3)[1]
        for e in engines:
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
    pairs = [("Snakehead", "PyPy"), ("Snakehead", "before"), ("VM with JIT", "before, VM with JIT")]
    ratios = [(x, y) for x, y in pairs if {x, y} <= set(engines)]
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
