#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""The dict measurements of docs/design/dict-speed.md. `python bench/dict/run.py time|ins|mem|all
[--quick] [--impls=typed,vm] [--kinds=int,tup] [--sizes=8,1000] [--runs=N] [--jobs=N] [--out=NAME] [--built]`,
from the repository root after `dune build` and `python runtime/vm/build.py`. --built: with the programs as they are.
--jobs: so many at once, each on a CPU of its own (not for the times of 1,000,000 entries). Needs clang++, valgrind, node, pypy3 and
python3.14. Works in build/bench-dict/ and prints JSON there (time.json, ins.json, mem.json)."""
import collections
import concurrent.futures
import json
import os
import queue
import re
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(ROOT / "bench"))
import originals  # noqa: E402
SNK = str(ROOT / "_build/default/compiler/ocaml/src/cli/main.exe")
SHVM = os.environ.get("SNAKEHEAD_SHVM", str(ROOT / "build/vm/shvm"))
KINDS = ("int", "sstr", "lstr", "tup")
OPS = "get_hit get_miss read write in_hit in_miss insert copy del count keys values items".split()
QUICK = "--quick" in sys.argv
TARGET = 100000 if QUICK else 4000000


def option(name, default):
    return next((a.split("=", 1)[1] for a in sys.argv if a.startswith(f"--{name}=")), default)


ALL = "typed,nohints,vm,cpython,pypy,node,cpp,any,vmany"
IMPLS = option("impls", ALL).split(",")
SIZES = [int(n) for n in option("sizes", "8,1000,1000000").split(",")]
JOBS = int(option("jobs", "1"))
RUNS = int(option("runs", "1" if QUICK else "3"))
KINDS = tuple(option("kinds", ",".join(KINDS)).split(","))


def sh(cmd):
    p = subprocess.run(cmd, capture_output=True, text=True)
    if p.returncode:
        sys.exit(f"{' '.join(cmd)}\n{p.stderr[-2000:]}")
    return p


def exe(stem):
    return f"out/{stem}/clang-release/{stem}.exe"


def build():
    sh([sys.executable, str(HERE / "gen.py")])
    def program(stem):
        sh([SNK, "build", f"{stem}.py", "--release", "--cc", "clang", '--config=profile.release.debug="none"', "-o", f"out/{stem}"])
        found = next(Path(f"out/{stem}").glob(f"*-release/{stem}.exe"))
        Path(exe(stem)).parent.mkdir(exist_ok=True)
        if found != Path(exe(stem)):
            shutil.copy(found, exe(stem))
        sh([SNK, "vm", f"{stem}.py", "-o", f"{stem}.shbc"])

    # (the first alone: it makes the runtime, which the others share)
    stems = [f"{p}_{kind}" for kind in KINDS for p in "dyam"]
    program(stems[0])
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        list(pool.map(program, stems[1:]))
    sh(["clang++", "-std=c++20", "-O3", str(HERE / "cpp.cpp"), "-o", "cpp.exe"])
    sh(["clang++", "-std=c++20", "-O3", str(HERE / "mem.cpp"), "-o", "mem.exe"])


def command(impl, kind, args, p="d"):
    return {
        "typed": [exe(f"{p}_{kind}")],
        "nohints": [exe(f"y_{kind}")],
        "any": [exe(f"a_{kind}")],
        "vm": [SHVM, f"{p}_{kind}.shbc"],
        "vmany": [SHVM, f"a_{kind}.shbc"],
        "cpython": ["python3.14", f"{p}_{kind}.py"],
        "pypy": ["pypy3", f"{p}_{kind}.py"],
        "node": ["node", str(HERE / ("js.mjs" if p == "d" else "mem.mjs")), kind],
        "cpp": ["./cpp.exe" if p == "d" else "./mem.exe", kind],
    }[impl] + args


def times():
    res = collections.defaultdict(list)
    sums = {}
    cpus = queue.SimpleQueue()
    for cpu in range(JOBS):
        cpus.put(cpu)

    def one(job):
        kind, n, impl = job
        cpu = cpus.get()
        try:
            return sh(["taskset", "-c", str(cpu), *command(impl, kind, [str(n), ",".join(OPS), str(TARGET)])]).stdout
        finally:
            cpus.put(cpu)

    todo = [(kind, n, impl) for kind in KINDS for n in SIZES for impl in IMPLS]
    for run in range(RUNS):
        with concurrent.futures.ThreadPoolExecutor(JOBS) as pool:
            for (kind, n, impl), out in zip(todo, pool.map(one, todo)):
                for line in out.splitlines():
                    f = line.split()
                    if f[0] == "res":
                        res[f"{impl}|{kind}|{n}|{f[1]}"].append(float(f[3]))
                        continue
                    # (Node's tuple keys are strs, whose k[0] is another number)
                    if impl == "node" and kind == "tup" and f[1] in ("keys", "items"):
                        continue
                    if sums.setdefault((kind, n, f[1]), f[2]) != f[2]:
                        sys.exit(f"{impl} {kind} {n} {f[1]}: {f[2]}, not {sums[kind, n, f[1]]}")
        print("run", run, file=sys.stderr, flush=True)
    for key, v in res.items():
        res[key] = min(v)
    for key in res:
        if key.endswith("|del"):   # (the program's "del" is a copy and then the deletions)
            res[key] -= res[key[:-3] + "copy"]
    return res


def instructions():
    def count(impl, kind, op):
        smc = ["--smc-check=all"] if impl.startswith("vm") else []
        cmd = command(impl, kind, ["1000", op, "200000"])
        if impl == "cpython":
            cmd[0] = os.path.realpath(shutil.which(cmd[0]))
        p = sh(["valgrind", "--tool=cachegrind", "--cache-sim=no", "--cachegrind-out-file=/dev/null", *smc, *cmd])
        return int(re.search(r"I\s+refs:\s+([\d,]+)", p.stderr)[1].replace(",", ""))

    todo = [(impl, kind, op) for impl in ("typed", "any", "vm", "vmany", "cpython", "cpp") if impl in IMPLS for kind in KINDS for op in ("none", *OPS)]
    with concurrent.futures.ThreadPoolExecutor(JOBS) as pool:
        counts = dict(zip(todo, pool.map(lambda job: count(*job), todo)))
    res = {}
    for impl, kind, op in todo:
        if op != "none":
            # 200 passes and 40 to warm up (count: 50 and 10, of 4000 items)
            res[f"{impl}|{kind}|{op}"] = (counts[impl, kind, op] - counts[impl, kind, "none"]) / 240000
    for key in res:
        if key.endswith("|del"):
            res[key] -= res[key[:-3] + "copy"]
    return res


def memory():
    def peak(cmd):
        p = subprocess.Popen(cmd, stdout=subprocess.DEVNULL)
        _, status, use = os.wait4(p.pid, 0)
        if status:
            sys.exit(f"failed: {cmd}")
        return use.ru_maxrss * 1024

    res = {}
    for kind in KINDS:
        for n, m in ((8, 100000), (1000, 1000), (1000000, 1)):
            for impl in (i for i in ("typed", "vm", "cpython", "pypy", "node", "cpp") if i in IMPLS):
                a, b = (sorted(peak(command(impl, kind, [str(n), str(m), str(made)], "m")) for _ in range(3))[1]
                        for made in (0, 1))
                res[f"{impl}|{kind}|{n}"] = (b - a) / (n * m)
    return res


def main():
    originals.check("bench/dict/")
    what = sys.argv[1] if len(sys.argv) > 1 else "all"
    work = ROOT / "build/bench-dict"
    work.mkdir(parents=True, exist_ok=True)
    os.chdir(work)
    if "--built" not in sys.argv:
        build()
    for name, f in (("time", times), ("ins", instructions), ("mem", memory)):
        if what in (name, "all"):
            Path(f"{option('out', name)}.json").write_text(json.dumps(f(), indent=1))


main()
