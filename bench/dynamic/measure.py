# SPDX-License-Identifier: MIT
"""Code without type hints: the C++ path and the register VM against CPython and Cython.

    python bench/dynamic/measure.py [PROGRAM ...] [--runs 9] [--no-cython] [--no-instructions]
                                    [--no-times] [--ops] [--json FILE]

Each program of this directory (`# snakehead: mode=python`, nothing annotated) is built once per
engine: Snakehead's release profile, shvm, Cython (the same file, embedded; left out where cython
is not installed), and typed/'s twin of it, with hints, on both of Snakehead's paths. The engines take
turns, one process at a time, and the fastest run of each counts: a shared machine's noise only ever
adds. Every output must be CPython's (the interpreter that runs this script).

Instructions are valgrind's, for one step of the program's loop (one call of fib): a run of
size SIZES[1] less one of SIZES[0], so that the start does not count. They repeat from run to run
where a time does not. The last table is the size of the program's own code: the text of its objects.

--ops measures ops.py instead: the instructions of one operation on values of no known type, an
empty loop's taken off.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import sysconfig
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(ROOT / "bench"))
import originals  # noqa: E402
OUT = ROOT / "build" / "dynamic"
SNAKEHEAD = ROOT / "_build/default/compiler/ocaml/src/cli/main.exe"
ENGINES = ["CPython", "Cython", "VM", "C++", "VM typed", "C++ typed"]


def calls(n: int) -> int:
    """How many calls fib(n) makes."""
    a, b = 1, 1
    for _ in range(n - 1):
        a, b = b, a + b + 1
    return b


# program: the two sizes the instructions are counted at, and the steps a size makes
SIZES: dict[str, tuple[tuple[int, int], Callable[[int], int]]] = {"fib": ((12, 17), calls), "loop": ((2000, 12000), int), "lists": ((3, 13), lambda n: n * 1000), "floats": ((2000, 12000), int),
         "attrs": ((2000, 12000), int)}


def must(cmd: list[str], **kw: object) -> subprocess.CompletedProcess[str]:
    r: subprocess.CompletedProcess[str] = subprocess.run(cmd, check=False, capture_output=True, text=True, cwd=ROOT, **kw)  # type: ignore[call-overload]
    if r.returncode != 0:
        raise SystemExit(f"{' '.join(cmd)}: exit status {r.returncode}\n{(r.stdout + r.stderr)[-3000:]}")
    return r


def build(job: tuple[str, str]) -> list[str]:
    """The command that runs the program on the engine."""
    name, engine = job
    src = HERE / ("typed" if engine.endswith("typed") else ".") / f"{name}.py"
    out = OUT / engine.replace(" ", "-").replace("+", "p") / name
    out.mkdir(parents=True, exist_ok=True)
    if engine == "CPython":
        return [sys.executable, str(src)]
    if engine == "Cython":
        c = out / f"{name}.c"
        must([shutil.which("cython") or "cython", "-3", "--embed", str(src), "-o", str(c)])
        lib = sysconfig.get_config_var("LIBDIR")
        must(["clang", "-O2", "-I", sysconfig.get_path("include"), str(c), "-o", str(out / name), f"-L{lib}", f"-Wl,-rpath,{lib}",
              f"-lpython{sysconfig.get_config_var('LDVERSION')}", "-lm"])
        return [str(out / name)]
    if engine.startswith("VM"):
        must([str(SNAKEHEAD), "build", "--vm", str(src), "-o", str(out / f"{name}.shbc")])
        return [str(OUT / "vm" / "shvm"), str(out / f"{name}.shbc")]
    must([str(SNAKEHEAD), "build", str(src), "--cc", "clang", "--release", '--config=profile.release.debug="none"', "--build-dir", str(out)])
    return [str(next(out.glob(f"*-release/{name}.exe")))]


def text_size(name: str, engine: str) -> int:
    """The bytes of machine code clang makes of the program's own source, without link-time optimisation."""
    out = OUT / engine.replace(" ", "-").replace("+", "p") / name
    src = next(out.glob(f"*-release/{name}.cpp"))
    obj = out / "size.o"
    must(["clang++", "-std=c++20", "-O2", "-ffp-contract=off", "-fno-exceptions", "-fno-rtti", "-DSNAKEHEAD_NO_MODULES", "-I", str(src.parent),
          "-I", str(ROOT / "runtime/include"), "-c", str(src), "-o", str(obj)])
    sizes = must(["llvm-size", "-A", str(obj)]).stdout
    return sum(int(m[1]) for m in re.finditer(r"^\.text\S*\s+(\d+)", sizes, re.MULTILINE))


def instructions(cmd: list[str], sizes: tuple[int, int], steps: Callable[[int], int] = int) -> float:
    got = []
    for n in sizes:
        r = must(["valgrind", "--tool=cachegrind", "--cache-sim=no", "--cachegrind-out-file=/dev/null", *cmd, str(n)],
                 env=ENV | {"PYTHONMALLOC": "pymalloc"})
        found = re.search(r"I\s+refs:\s+([\d,]+)", r.stderr)
        assert found, r.stderr
        got.append(int(found[1].replace(",", "")))
    return (got[1] - got[0]) / (steps(sizes[1]) - steps(sizes[0]))


ENV = os.environ | {"PYTHONPATH": str(ROOT / "cpython-compat"), "PYTHONHASHSEED": "0", "SNAKEHEAD_HASH_SEED": "0"}


def table(title: str, rows: dict[str, dict[str, float]], names: list[str], form: str) -> None:
    print(f"\n{title}\n\n| | " + " | ".join(names) + " |\n|---" + "|---:" * len(names) + "|")
    for engine, row in rows.items():
        print(f"| {engine} | " + " | ".join(form.format(row[n]) if n in row else "" for n in names) + " |")


def operations(engines: list[str]) -> dict[str, dict[str, float]]:
    """The instructions of each operation of ops.py, by engine."""
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        cmds = dict(zip(engines, pool.map(lambda e: build(("ops", e)), engines)))
        names = must([*cmds["CPython"], "list"], env=ENV).stdout.split()
        jobs = [(e, n) for e in engines for n in names]
        for e in engines[1:]:   # (the whole program's answers, once)
            for n in names:
                if must([*cmds[e], n, "3"], env=ENV).stdout != must([*cmds["CPython"], n, "3"], env=ENV).stdout:
                    raise SystemExit(f"ops.py {n}, {e}: the output is not CPython's")
        counts = dict(zip(jobs, pool.map(lambda j: instructions([*cmds[j[0]], j[1]], (1000, 3000)), jobs)))
    return {n: {e: counts[e, n] - (counts[e, "empty"] if n != "empty" else 0) for e in engines} for n in names}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("programs", nargs="*")
    ap.add_argument("--runs", type=int, default=9)
    ap.add_argument("--no-cython", action="store_true")
    ap.add_argument("--no-instructions", action="store_true")
    ap.add_argument("--no-times", action="store_true")
    ap.add_argument("--json", type=Path, help="also write the figures here")
    ap.add_argument("--ops", action="store_true", help="the instructions of each operation of ops.py")
    a = ap.parse_args()
    originals.check("bench/dynamic/")
    names = a.programs or list(SIZES)
    engines = [e for e in ENGINES if e != "Cython" or not (a.no_cython or shutil.which("cython") is None)]
    must([sys.executable, "runtime/vm/build.py", "-o", str(OUT / "vm")])
    if a.ops:
        engines = [e for e in engines if not e.endswith("typed")]
        ops = operations(engines)
        table("Instructions an operation", ops, engines, "{:.0f}")
        if a.json:
            a.json.write_text(json.dumps(ops, indent=1) + "\n")
        return 0
    jobs = [(n, e) for n in names for e in engines]
    first: dict[str, tuple[str, str]] = {}  # one of each engine alone, so that the runtime is compiled once
    for j in jobs:
        first.setdefault(j[1], j)
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        cmds = dict(zip(first.values(), pool.map(build, first.values())))
        rest = [j for j in jobs if j not in cmds]
        cmds |= dict(zip(rest, pool.map(build, rest)))
    figures: dict[str, dict[str, dict[str, float]]] = {}
    if not a.no_times:
        times: dict[str, dict[str, float]] = {e: {} for e in engines}
        for n in names:
            want = None
            for _ in range(a.runs):
                for e in engines:
                    r = must(cmds[n, e], env=ENV)
                    want = want or r.stdout
                    if r.stdout != want:
                        raise SystemExit(f"{n}, {e}: the output is not CPython's: {r.stdout!r}, not {want!r}")
                    t = float(re.search(r"^time: ([\d.]+) s$", r.stderr, re.MULTILINE)[1])  # type: ignore[index]
                    times[e][n] = min(t, times[e].get(n, t))
        figures["seconds"] = times
        table(f"Seconds, the best of {a.runs}", times, names, "{:.4f}")
        table("CPython's time over the engine's", {e: {n: times["CPython"][n] / max(t, 1e-4) for n, t in r.items()} for e, r in times.items()},
              names, "{:.1f}")
    if not a.no_instructions:
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            counts = dict(zip(jobs, pool.map(lambda j: instructions(cmds[j], *SIZES[j[0]]), jobs)))
        figures["instructions"] = {e: {n: counts[n, e] for n in names} for e in engines}
        table("Instructions a step", figures["instructions"], names, "{:.0f}")
    compiled = [e for e in engines if e.startswith("C++")]
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        sized = dict(zip([(n, e) for n in names for e in compiled], pool.map(lambda j: text_size(*j), [(n, e) for n in names for e in compiled])))
    figures["text"] = {e: {n: sized[n, e] for n in names} for e in compiled}
    table("Bytes of machine code of the program's own source", figures["text"], names, "{:.0f}")
    if a.json:
        a.json.write_text(json.dumps(figures, indent=1) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
