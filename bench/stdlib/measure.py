# SPDX-License-Identifier: MIT
"""Measures the standard library: python bench/stdlib/measure.py [names of files, as csv] > table.

Each file runs under CPython 3.14, PyPy and Snakehead (typed, and as dynamic code), two
implementations at a time, on cores of their own; the table has nanoseconds and Snakehead's ratios to the faster of the two."""
import hashlib
import json
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import originals  # noqa: E402
OUT = os.environ.get("BENCH_OUT", os.path.join(HERE, "build"))
SNAKEHEAD = os.environ.get("SNAKEHEAD", os.path.join(HERE, "../../_build/default/compiler/ocaml/src/cli/main.exe"))
CPYTHON = os.environ.get("CPYTHON", "python3.14")
PYPY = os.environ.get("PYPY", "pypy3")


def build(job):
    name, mode = job
    out = os.path.join(OUT, mode, name)
    command = [SNAKEHEAD, "build", os.path.join(HERE, name + ".py"), "--release", "-j", "1", "--build-dir", out]
    done = subprocess.run(command + (["--mode=python"] if mode == "dynamic" else []), capture_output=True, text=True)
    if done.returncode:
        print(f"{name} ({mode}): {done.stdout[-1500:]}{done.stderr[-1500:]}", file=sys.stderr)
        return None
    for root, _, files in os.walk(out):
        if name + ".exe" in files:
            return [os.path.join(root, name + ".exe")]
    raise FileNotFoundError(name)


def kept(python, name):
    """Where the results of a CPython or PyPy are kept, by the text of the benchmark."""
    text = b"".join(open(os.path.join(HERE, f), "rb").read() for f in (name + ".py", "harness.py"))
    return os.path.join(OUT, f"{python.replace('/', '_')}-{name}-{hashlib.sha256(text).hexdigest()[:12]}.json")


def measure(core, commands):
    found = {}
    for name, command in commands:
        if command is None:
            continue
        path = kept(command[0], name) if len(command) == 2 else ""
        if os.path.exists(path):
            found.update({(name, case): tuple(v) for case, v in json.load(open(path)).items()})
            continue
        done = subprocess.run(["taskset", "-c", str(core), *command], cwd=HERE, capture_output=True, text=True)
        if done.returncode:
            print(f"{name}: {command[0]}: {done.stderr[-800:]}", file=sys.stderr)
        for line in done.stdout.splitlines():
            case, ns, check = line.split("\t")
            found[name, case] = float(ns), check
        if path and not done.returncode:
            with open(path, "w") as file:
                json.dump({case: v for (n, case), v in found.items() if n == name}, file)
    return found


def main():
    originals.check("bench/stdlib/")
    names = sys.argv[1:] or sorted(f[:-3] for f in os.listdir(HERE) if f[:2] in ("b_", "d_"))
    names = [n if n[1] == "_" else "b_" + n for n in names]
    jobs = [(n, m) for n in names for m in ("typed", "dynamic") if n[0] == "b" or m == "dynamic"]
    with ThreadPoolExecutor(4) as pool:
        built = dict(zip(jobs, pool.map(build, jobs)))
    columns = [[(n, [python, n + ".py"]) for n in names] for python in (CPYTHON, PYPY)]
    columns += [[(n, built.get((n, m))) for n in names] for m in ("typed", "dynamic")]
    with ThreadPoolExecutor(2) as pool:   # (two of four cores: they may be threads of two)
        cpython, pypy = pool.map(measure, (0, 2), columns[:2])
        typed, dynamic = pool.map(measure, (0, 2), columns[2:])
    print("| case | CPython ns | PyPy | typed | dynamic | typed/best | dynamic/best |")
    print("|---|--:|--:|--:|--:|--:|--:|")
    for key, (ns, check) in cpython.items():
        cells = [f"{ns:.1f}"]
        best = min(ns, pypy.get(key, (ns, ""))[0])
        ratios = []
        for column in (pypy, typed, dynamic):
            got = column.get(key)
            if got and got[1] != check:
                print(f"{key}: {got[1]} is not CPython's {check}", file=sys.stderr)
            cells.append(f"{got[0]:.1f}" if got else "-")
            if column is not pypy:
                ratios.append(f"{got[0] / best:.2f}" if got else "-")
        print("| " + " | ".join([key[0][2:] + ": " + key[1], *cells, *ratios]) + " |")


main()
