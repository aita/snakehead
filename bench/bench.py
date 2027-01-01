# SPDX-License-Identifier: MIT
"""Reproducible benchmarks behind "Python at native speed.": Snakehead against hand-written C++
and CPython, on programs that print the same output in every implementation.

    python bench/bench.py              # build everything, check the outputs, measure, print Markdown
    python bench/bench.py --runs 3     # fewer runs per cell (default 5)
    python bench/bench.py --quick      # the small sizes only (a smoke test)

What it builds and runs (see bench/README.md):

- CPython: the `.py` file as it is (the same file Snakehead compiles).
- C++: the hand-written programs in tools/bench_drafts/langs/cpp, `clang++ -std=c++20
  -ffp-contract=off` at -O2 and at -O3, the level of the release profile.
- Snakehead: `snakehead build --release` without debug information with clang (the release profile, ThinLTO
  where lld is found).

Each program runs at two sizes. At the small size every implementation runs, CPython included,
and every output must equal CPython's. At the large size CPython is left out (it would take
minutes) and the compiled outputs must equal each other. A cell is the median of the runs, with
the fastest in brackets; the time is the program's own (printed on stderr), not the process's.

binary-trees is measured twice: as a plain program (no host: it collects at the safe points of
its compiled code, Snakehead 0.2) and driven by a host that takes a collector step after every
tree too (bench/bintrees_gc).
"""
from __future__ import annotations

import argparse
import os
import platform
import re
import shutil
import statistics
import subprocess
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent          # snakehead/
sys.path.insert(0, str(ROOT / "bench"))
import fetch  # noqa: E402
import originals  # noqa: E402
LANGS = ROOT / "tools" / "bench_drafts" / "langs"
BENCH = ROOT / "bench"
CPP = {"C++ -O2": "-O2", "C++ -O3": "-O3"}   # the release profile is -O3; -O2 is what older figures are against
PORT = "‡"
EXE = ".exe" if os.name == "nt" else ""
TIME_RE = re.compile(r"^(?:render|step|time): ([\d.]+) (s|ms per frame)$", re.M)


@dataclass
class Program:
    name: str
    what: str
    py: Path                         # what CPython runs and Snakehead compiles
    cpp: Path | None                 # the hand-written C++
    small: list[str]
    large: list[str]
    project: Path | None = None      # a snakehead.toml (a host-driven program)
    cwd: Path | None = None          # where CPython runs it (for a driver importing its module)
    snakehead_src: Path | None = None   # what Snakehead compiles, when not `py`
    exes: dict[str, Path] = field(default_factory=dict)


PROGRAMS = [
    Program("aobench", "value types (a frozen dataclass with operators), math, random",
            ROOT / "tests" / "corpus" / "aobench.py", LANGS / "cpp" / "aobench.cpp", ["32", "1"], ["256", "2"]),
    Program("nbody", "float fields, pairwise loop",
            LANGS / "snakehead" / "nbody.py", LANGS / "cpp" / "nbody.cpp", ["20000"], ["5000000"]),
    Program("bintrees", "allocation; no host, collected at safe points",
            LANGS / "snakehead" / "bintrees.py", LANGS / "cpp" / "bintrees.cpp", ["12"], ["18"]),
    Program("bintrees, collector", "the same work driven by a host, a collector step after every tree",
            BENCH / "bintrees_gc" / "run.py", LANGS / "cpp" / "bintrees.cpp", ["12"], ["18"],
            project=BENCH / "bintrees_gc" / "snakehead.toml", cwd=BENCH / "bintrees_gc",
            snakehead_src=BENCH / "bintrees_gc" / "bintrees.py"),
]


def sh(cmd: list[str], cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, cwd=cwd)


def must(cmd: list[str], cwd: Path | None = None) -> str:
    r = sh(cmd, cwd)
    if r.returncode != 0:
        sys.exit(f"failed: {' '.join(cmd)}\n{r.stdout}{r.stderr}")
    return r.stdout + r.stderr


def snakehead_exe() -> Path:
    must(["dune", "build"], cwd=ROOT)
    return ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"


def build_all(build: Path, clangxx: str) -> None:
    snk = snakehead_exe()
    (build / "cpp").mkdir(parents=True, exist_ok=True)
    for p in PROGRAMS:
        if p.cpp is not None:
            for impl, level in CPP.items():
                exe = build / "cpp" / (p.cpp.stem + level + EXE)
                if not exe.exists() or exe.stat().st_mtime < p.cpp.stat().st_mtime:
                    must([clangxx, "-std=c++20", level, "-ffp-contract=off", str(p.cpp), "-o", str(exe)])
                p.exes[impl] = exe
        out = build / "snakehead" / p.name.replace(", ", "_")
        cmd = [str(snk), "build", str(p.snakehead_src or p.py), "--cc", "clang", "--release", '--config=profile.release.debug="none"',
               "--build-dir", str(out)]
        if p.project is not None:
            # (its driver imports the runtime as a module: `import snakehead;`)
            cmd += ["--manifest-path", str(p.project), "--config=build.cxx-modules=true"]
        must(cmd, cwd=ROOT)
        stem = (p.snakehead_src or p.py).stem
        found = sorted(out.glob(f"*-release/{stem}.exe"))   # (.exe on every system)
        if not found:
            sys.exit(f"no executable for {p.name} under {out}")
        p.exes["Snakehead"] = found[0]


def run_once(cmd: list[str], cwd: Path | None) -> tuple[float, str, str]:
    r = sh(cmd, cwd)
    if r.returncode != 0:
        sys.exit(f"failed ({r.returncode}): {' '.join(cmd)}\n{r.stderr}")
    m = TIME_RE.search(r.stderr)
    if m is None:
        sys.exit(f"no time on stderr: {' '.join(cmd)}\n{r.stderr}")
    return float(m.group(1)), r.stdout, r.stderr


@dataclass
class Cell:
    median: float
    best: float
    unit: str
    note: str = ""


def measure(cmd: list[str], cwd: Path | None, runs: int) -> tuple[Cell, str]:
    times, out, err = [], None, ""
    for _ in range(runs):
        t, o, err = run_once(cmd, cwd)
        if out is not None and o != out:
            sys.exit(f"output changed between runs: {' '.join(cmd)}")
        out = o
        times.append(t)
    unit = "ms per frame" if "ms per frame" in err else "s"
    note = ""
    for ln in err.splitlines():
        if ln.startswith("collector:"):
            note = ln.removeprefix("collector: ")
    return Cell(statistics.median(times), min(times), unit, note), out or ""


def fmt(c: Cell | None) -> str:
    if c is None:
        return "–"
    digits = 4 if c.median < 1 else 3
    return f"{c.median:.{digits}f} ({c.best:.{digits}f})"


def aobench_original(build: Path, clang: str, runs: int) -> float:
    """The seconds of ao.c as its author has it: it writes ao.ppm into the current directory, and its size is fixed."""
    _, url, commit, *_ = next(x for x in originals.FETCHED if x[0] == "aobench")
    out = build / "original"
    out.mkdir(parents=True, exist_ok=True)
    must([clang, "-O3", "-ffp-contract=off", str(fetch.checkout(url, commit) / "ao.c"), "-o", str(out.resolve() / "ao"), "-lm"])
    times = []
    for _ in range(runs):
        began = time.perf_counter()
        must([str(out.resolve() / "ao")], cwd=out)
        times.append(time.perf_counter() - began)
    return statistics.median(times)


def tool_version(cmd: list[str]) -> str:
    r = sh(cmd)
    return (r.stdout or r.stderr).splitlines()[0].strip() if r.returncode == 0 else "?"


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--runs", type=int, default=5)
    ap.add_argument("--quick", action="store_true", help="the small sizes only")
    ap.add_argument("--build-dir", type=Path, default=ROOT / "build" / "bench")
    ap.add_argument("--clang", default="clang++", help="the C++ compiler for the hand-written programs")
    a = ap.parse_args()
    originals.check("bench/bintrees_gc/", "tools/bench_drafts/langs/", "tests/corpus/")
    if shutil.which(a.clang) is None:
        sys.exit(f"{a.clang} not found")

    build_all(a.build_dir, a.clang)
    py = sys.executable
    commit = sh(["git", "rev-parse", "--short", "HEAD"], cwd=ROOT).stdout.strip()
    lines = ["## Benchmarks (bench/bench.py)", "",
             f"- Commit {commit}; {platform.system()} {platform.release()}, {platform.machine()}, "
             f"{platform.processor() or '?'}; {os.cpu_count()} logical CPUs.",
             f"- {tool_version([a.clang, '--version'])}; CPython {platform.python_version()}.",
             f"- {a.runs} run{'' if a.runs == 1 else 's'} per cell: median (fastest). Seconds.", ""]

    sizes = [("small", "all outputs equal CPython's")] + ([] if a.quick else [("large", "compiled outputs equal")])
    notes: list[str] = []
    for size, rule in sizes:
        with_py = size == "small"
        head = "| program | size | " + ("CPython | " if with_py else "") + "C++ -O2 | C++ -O3 | Snakehead | / C++ -O2 | / C++ -O3 |"
        lines += [f"### {size.capitalize()} size ({rule})", "", head,
                  "|---|---|" + ("---|" if with_py else "") + "---|---|---|---|---|"]
        for p in PROGRAMS:
            args = p.small if size == "small" else p.large
            cells: dict[str, Cell] = {}
            outs: dict[str, str] = {}
            if with_py:
                cells["CPython"], outs["CPython"] = measure([py, str(p.py), *args], p.cwd, 1 if size == "small" else a.runs)
            for impl in (*CPP, "Snakehead"):
                cells[impl], outs[impl] = measure([str(p.exes[impl]), *args], None, a.runs)
            want = outs["CPython"] if with_py else outs["C++ -O3"]
            for impl, o in outs.items():
                if o != want:
                    sys.exit(f"{p.name} {' '.join(args)}: {impl}'s output differs")
            ratios = [f"{cells['Snakehead'].median / cells[impl].median:.2f}" for impl in CPP]
            row = f"| {p.name}{PORT} | {' '.join(args)} | " + (f"{fmt(cells['CPython'])} | " if with_py else "")
            lines.append(row + " | ".join([*(fmt(cells[impl]) for impl in (*CPP, "Snakehead")), *ratios]) + " |")
            if cells["Snakehead"].note:
                notes.append(f"- {p.name} {' '.join(args)}, collector: {cells['Snakehead'].note}")
        lines.append("")
    if not a.quick:
        took = aobench_original(a.build_dir, a.clang.replace("clang++", "clang"), a.runs)
        lines += [f"aobench's original, ao.c at 256×256, 2×2, clang -O3, the whole process: {took:.4f} s.", ""]
    lines += [f"{PORT} Not the original program: " + "; ".join(f"{n} is {why}" for n, why in originals.PORTS.items()), ""]
    lines += ["CPython at the small size is one run. Programs: " +
              "; ".join(f"{p.name}: {p.what}" for p in PROGRAMS) + ".", ""] + notes
    print("\n".join(lines))


if __name__ == "__main__":
    main()
