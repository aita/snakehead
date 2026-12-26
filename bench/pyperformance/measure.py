# SPDX-License-Identifier: MIT
"""pyperformance on code without type hints: Snakehead beside PyPy and CPython.

    python bench/pyperformance/measure.py [--only NAME ...] [--runs 3] [--seconds 2] [--json FILE]
                                          [--engines NAME ...] [--tree DIR] [--before DIR] [--build]

The programs are https://github.com/python/pyperformance at a pinned commit, fetched into a cache
outside the repository (bench/fetch.py): those of its benchmarks that need the standard library alone,
without asyncio, sockets, processes and sqlite3. programs.py says what is timed of each. Every engine
runs the same copy: what follows `if __name__ == "__main__":`, which starts pyperf, is a loop that times
each call, and `import pyperf` is `import time as pyperf`. Snakehead builds it with --dynamic; PyPy is
PYPY, or pypy3 on PATH; CPython is the interpreter that runs this script.

A figure is the milliseconds of one call, the fastest of all (of one of the suite's loops, where a function
makes several). A run is a process that calls the program for --seconds, after a run of one call that says
how many fit, and 30 s at most (a call can take longer than what it times); the engines take turns.
--before measures a second checkout of Snakehead in the same turns.
A program that does not build, fails or gives another result than CPython has a word in the table and the
reason below it. --build only builds the programs and compares their results.
`no-bigint` is Snakehead with --no-bigint (ints of 64 bits that wrap), `VM with JIT` and `VM` the register VM.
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
import textwrap
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "bench"))
import fetch  # noqa: E402
from programs import PROGRAMS, Case  # noqa: E402

OUT = ROOT / "build" / "pyperformance"
URL = "https://github.com/python/pyperformance"
COMMIT = "2ab96f98f98274d07ebfdfd66e4f021723179706"
CASES = {case: name for name, program in PROGRAMS.items() for case in program.cases}
CASE = """
def case_@NAME@(count):
    import time

@PREPARE@
    started = time.perf_counter()
    for _ in range(count):
        began = time.perf_counter()
        if began - started > 30.0:
            break
        result = @CALL@
        took = @TOOK@
        print("%.9f" % took)
    print("= %r" % (@CHECK@,))
"""
MAIN = """
def run_case():
    import sys

    chosen, calls = sys.argv[1], int(sys.argv[2])
@CHOICES@

if __name__ == "__main__":
    run_case()
"""
ENGINES = ["Snakehead", "before", "no-bigint", "VM with JIT", "before, VM with JIT", "VM", "PyPy", "CPython"]
JITS = ("PyPy", "VM with JIT", "before, VM with JIT")
PYPERF = re.compile(r"^import pyperf$", re.M)
TIME = re.compile(r"^(\d+\.\d{9})$", re.M)
CHECKED = re.compile(r"^= (.*)", re.M | re.S)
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
        lines = [x for x in (r.stdout + r.stderr).splitlines() if x.strip() and not x.startswith(("0.", "1.", "= "))]
        why = next((x for x in lines if "error:" in x), lines[-1] if lines else f"exit status {r.returncode}")
        raise Failed(word, why.strip().replace(str(ROOT) + os.sep, ""))
    return r.stdout


def case_text(name: str, case: Case) -> str:
    prepare = textwrap.indent(case.prepare, "    ") + "\n" if case.prepare else ""
    took = f"result / {case.loops}" if case.loops else "time.perf_counter() - began"
    return (CASE.replace("@NAME@", name).replace("@PREPARE@\n", prepare).replace("@CALL@", case.call).replace("@TOOK@", took)
            .replace("@CHECK@", case.check))


def source(name: str) -> Path:
    """The copy of a program that every engine runs."""
    program = PROGRAMS[name]
    suite = fetch.checkout(URL, COMMIT) / "pyperformance/data-files/benchmarks" / f"bm_{name}"
    text = (suite / "run_benchmark.py").read_text(encoding="utf-8")
    body, main, _ = text.partition("\nif __name__ == ")
    if not main or len(PYPERF.findall(body)) != 1:
        sys.exit(f"{name} is not as this script expects")
    more = program.more
    if "@SPLINES@" in more:
        body, _, rest = body.partition("\ndef main(runner, args):\n    splines = [\n")
        more = more.replace("@SPLINES@", rest.partition("\n    ]\n")[0])
    for old, new in program.edits:
        if body.count(old) != 1:
            sys.exit(f"{name} is not as programs.py expects: {old}")
        body = body.replace(old, new)
    where = OUT / "source" / name
    shutil.rmtree(where, ignore_errors=True)
    shutil.copytree(suite, where, ignore=shutil.ignore_patterns("run_benchmark.py", "*.toml"))
    for other in where.glob("*.py"):
        other.write_text(PYPERF.sub("import time as pyperf", other.read_text(encoding="utf-8")), encoding="utf-8")
    choices = "".join(f'    {"if" if i == 0 else "elif"} chosen == "{c}":\n        case_{c}(calls)\n' for i, c in enumerate(program.cases))
    path = where / f"bm_{name}.py"   # (not the name of a standard module)
    path.write_text(PYPERF.sub("import time as pyperf", body) + "\n" + more
                    + "\n".join(case_text(c, case) for c, case in program.cases.items()) + "\n" + MAIN.replace("@CHOICES@\n", choices), encoding="utf-8")
    return path


def call(command: list[str], case: str, count: int, engine: str = "") -> tuple[list[float], str]:
    """The milliseconds of each call, in a process of their own, and what is checked."""
    out = run([*command, case, str(count)], "fails", engine)
    times, checked = TIME.findall(out), CHECKED.search(out)
    if not times or not checked:
        raise Failed("fails", "it printed no times")
    return [float(s) * 1000 for s in times], checked[1].strip()


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", nargs="+", metavar="NAME", choices=[*PROGRAMS, *CASES], default=list(PROGRAMS), help="programs, or cases of them")
    ap.add_argument("--engines", nargs="+", metavar="NAME", choices=ENGINES, default=ENGINES)
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--seconds", type=float, default=2, help="of a run's calls (default 2)")
    ap.add_argument("--build", action="store_true", help="no times: does it build, and are the results CPython's")
    ap.add_argument("--json", type=Path, help="also write the figures here")
    ap.add_argument("--tree", type=Path, default=ROOT, help="the checkout of Snakehead to measure (default: this one)")
    ap.add_argument("--before", type=Path, help="another checkout, measured in the same turns")
    a = ap.parse_args()
    engines = [e for e in a.engines if (not e.startswith("before") or a.before) and (e != "PyPy" or fetch.pypy())]
    trees = {e: a.before if e.startswith("before") else a.tree for e in engines if e in fetch.WAYS}
    builds = {e: fetch.Snakehead(t, e) for e, t in trees.items()}
    cases = [c for c in CASES if c in a.only or CASES[c] in a.only]
    names = list(dict.fromkeys(CASES[c] for c in cases))
    cells = [(c, e) for c in cases for e in engines]
    failed: dict[tuple[str, str], Failed] = {}
    commands: dict[tuple[str, str], list[str]] = {}   # by the program and the engine
    unbuilt: dict[tuple[str, str], Failed] = {}
    best: dict[tuple[str, str], float] = {}
    sources = {n: source(n) for n in names}

    def prepare(cell: tuple[str, str]) -> None:
        name, engine = cell
        if engine in builds:
            out = OUT / engine.lower().replace(",", "").replace(" ", "-") / name
            try:
                run(builds[engine].build(sources[name], out, "--dynamic"), "does not build")
                commands[cell] = builds[engine].command(sources[name], out)
                data = sources[name].parent / "data"
                if data.exists():   # (__file__ is the executable's own path there, or the image's)
                    shutil.copytree(data, Path(commands[cell][-1]).parent / "data", dirs_exist_ok=True)
            except Failed as problem:
                unbuilt[cell] = problem
        else:
            commands[cell] = [(fetch.pypy() or "") if engine == "PyPy" else sys.executable, "-B", str(sources[name])]

    with ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
        list(pool.map(prepare, [(n, e) for n in names for e in engines]))
    for c in cases:
        expected = call([sys.executable, "-B", str(sources[CASES[c]])], c, 1)[1]
        for e in engines:
            if (CASES[c], e) in unbuilt:
                failed[c, e] = unbuilt[CASES[c], e]
                continue
            try:
                times, checked = call(commands[CASES[c], e], c, 1, e)
                if checked != expected:
                    raise Failed("needs big ints" if e == "no-bigint" else "wrong result", f"{checked[:300]}, not {expected[:300]}")
                best[c, e] = min(times)
            except Failed as problem:
                failed[c, e] = problem
    for _ in range(0 if a.build else a.runs):
        for c, e in cells:
            if (c, e) not in failed:
                one = best[c, e] * max(1, PROGRAMS[CASES[c]].cases[c].loops)   # (milliseconds of the whole call)
                count = max(3, int(a.seconds * 1000 / one))
                if e in JITS:
                    count = max(count, min(10, int(20000 / one)))
                try:
                    best[c, e] = min([best[c, e], *call(commands[CASES[c], e], c, min(count, 100000), e)[0]])
                except Failed as problem:
                    failed[c, e] = problem

    for e in ("Snakehead", "before"):
        if e in trees:
            print(f"{e}: {fetch.version(trees[e])}. ", end="")
    print(f"{fetch.machine()}. pyperformance {COMMIT[:12]}. Milliseconds a call, the fastest.\n")
    pairs = [("Snakehead", "PyPy"), ("Snakehead", "before"), ("VM with JIT", "before, VM with JIT")]
    ratios = [(x, y) for x, y in pairs if {x, y} <= set(engines)]
    head = ["program", *engines, *(f"{x} / {y}" for x, y in ratios)]
    print("| " + " | ".join(head) + " |\n|---" + "|---:" * (len(head) - 1) + "|")
    for n in cases:
        row = [n, *(f"{best[n, e]:.2f}" if (n, e) not in failed else failed[n, e].word for e in engines)]
        row += [f"{best[n, x] / best[n, y]:.2f}" if (n, x) not in failed and (n, y) not in failed else "" for x, y in ratios]
        print("| " + " | ".join(row) + " |")
    for x, y in ratios:
        logs = [math.log(best[n, x] / best[n, y]) for n in cases if (n, x) not in failed and (n, y) not in failed]
        if logs:
            print(f"\n{x} / {y}, geometric mean of {len(logs)} programs: {math.exp(sum(logs) / len(logs)):.2f}")
    said = set()
    for (n, e), f in failed.items():
        reason = (CASES[n] if f.word == "does not build" else n, e, f.why)
        if reason not in said:
            said.add(reason)
            print(f"\n{reason[0]}, {e}: {f.word}: {f.why}")
    if a.json:
        a.json.write_text(json.dumps({
            "machine": fetch.machine(), "versions": {e: fetch.version(t) for e, t in trees.items()}, "commit": COMMIT,
            "ms": {n: {e: best[n, e] for e in engines if (n, e) not in failed} for n in cases},
            "failed": {n: {e: failed[n, e].why for e in engines if (n, e) in failed} for n in cases},
        }, indent=1) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
