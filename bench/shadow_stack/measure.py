# SPDX-License-Identifier: MIT
"""The cost of a shadow stack (docs/memory.md, "A shadow stack, measured"): each program built
in each mode of MODES (default "off live alloc all"; "ctx" too), as SNAKEHEAD_SHADOW_STACK
(compiler/ocaml/src/lower/shadow.ml), its outputs checked equal, its time measured (the median of
RUNS runs, the modes interleaved), its peak resident memory taken from one more run, and its
instructions counted under valgrind at a small size. Since the safe points (Snakehead 0.2,
step 2), a mode with frames also collects while the program runs, which "off" never does: the
time and the instructions then include the collector's work, and the peak shows what it frees.

    RUNS=11 python bench/shadow_stack/measure.py [program ...]

Needs the compiler built (dune build), clang++ and valgrind. Linux. Builds go to
build/shadow_stack/.
"""
import json
import os
import re
import statistics
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / "bench"))
import originals  # noqa: E402
originals.check("bench/shadow_stack/", "tools/bench_drafts/langs/", "tests/corpus/")
S = Path(__file__).resolve().parent
BUILD = ROOT / "build" / ("shadow_stack" + os.environ.get("BUILD_SUFFIX", ""))
SNK = Path(os.environ.get("SNK", ROOT / "_build/default/compiler/ocaml/src/cli/main.exe"))
L = ROOT / "tools/bench_drafts/langs/snakehead"
TIME = re.compile(r"(?:render|step|time): ([\d.]+) s")
# name, source, project, timed args, small args (valgrind)
PROGS = [
    ("aobench", ROOT / "tests/corpus/aobench.py", None, ["128", "2"], ["32", "1"]),
    ("nbody", L / "nbody.py", None, ["5000000"], ["100000"]),
    ("bintrees", L / "bintrees.py", None, ["18"], ["12"]),
        ("pixels", ROOT / "tests/corpus/pixels.py", None, ["4000", "3000"], ["400", "300"]),
    ("words", S / "words.py", None, ["40"], ["2"]),
    ("interp", S / "interp.py", None, ["4000"], ["100"]),
]
MODES = os.environ.get("MODES", "off live alloc all").split()
RUNS = int(os.environ.get("RUNS", "7"))

def build(name, src, proj, mode):
    out = BUILD / f"{name}-{mode}"
    env = dict(os.environ, SNAKEHEAD_NO_CACHE="1")
    env["SNAKEHEAD_SHADOW_STACK"] = mode
    cmd = [str(SNK), "build", str(src), "--cc", "clang", "--release", '--config=profile.release.debug="none"', "--build-dir", str(out)]
    if proj:
        cmd += ["--manifest-path", str(proj)]
    r = subprocess.run(cmd, env=env, capture_output=True, text=True, cwd=ROOT)
    if r.returncode:
        sys.exit(f"build {name} {mode}:\n{r.stdout}\n{r.stderr}")
    exe = sorted(out.glob(f"*-release/{src.stem}.exe")) or sorted(out.glob(f"*-release/{src.stem}"))
    if not exe:
        exe = sorted(p for p in out.rglob("*") if p.is_file() and os.access(p, os.X_OK) and p.suffix == "")
    frames = sum(f.read_text().count("Roots<") + f.read_text().count("SNK_ROOTS(") for f in out.rglob("*.cpp"))
    return exe[0], frames

def run(exe, args):
    t0 = time.perf_counter()
    r = subprocess.run([str(exe)] + args, capture_output=True, text=True)
    wall = time.perf_counter() - t0
    m = TIME.search(r.stderr)
    return r.stdout, float(m.group(1)) if m else wall

def peak_mb(exe, args):
    # (the largest resident set of the program, the only child of a small Python of its own)
    wrap = "import resource, subprocess, sys; subprocess.run(sys.argv[1:], capture_output=True); " \
           "print(resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss)"
    r = subprocess.run([sys.executable, "-c", wrap, str(exe)] + args, capture_output=True, text=True)
    return int(r.stdout.strip()) // 1024

def instr(exe, args):
    r = subprocess.run(["valgrind", "--tool=cachegrind", "--cache-sim=no", "--cachegrind-out-file=/dev/null", str(exe)] + args,
                       capture_output=True, text=True)
    m = re.search(r"I\s+refs:\s+([\d,]+)", r.stderr)
    return int(m.group(1).replace(",", ""))

if __name__ == "__main__":
    res = {}
    only = sys.argv[1:] or [p[0] for p in PROGS]
    for name, src, proj, big, small in PROGS:
        if name not in only: continue
        exes = {m: build(name, src, proj, m) for m in MODES}
        outs = {m: run(exes[m][0], small)[0] for m in MODES}
        assert len(set(outs.values())) == 1, name
        row = {}
        for m in MODES:
            row[m] = {"frames": exes[m][1], "instr": instr(exes[m][0], small), "times": []}
        for _ in range(RUNS):          # interleaved, so drift hits each mode alike
            for m in MODES:
                row[m]["times"].append(run(exes[m][0], big)[1])
        for m in MODES:
            row[m]["median"] = statistics.median(row[m]["times"])
            row[m]["peak_mb"] = peak_mb(exes[m][0], big)
        res[name] = row
        b = row["off"]
        print(name, " ".join(f"{m}: frames {row[m]['frames']} instr {row[m]['instr']/b['instr']-1:+.1%} time {row[m]['median']:.3f} ({row[m]['median']/b['median']-1:+.1%}) peak {row[m]['peak_mb']} MB" for m in MODES), flush=True)
    (BUILD / "results.json").write_text(json.dumps(res, indent=1, default=str))
