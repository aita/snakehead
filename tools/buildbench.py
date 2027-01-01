# SPDX-License-Identifier: MIT
"""Build speed: Snakehead against Rust on the same generated game code (COMPILER.md "Build speed").

    python tools/buildbench.py                      # chain and wide, 100 modules
    python tools/buildbench.py -n 400               # the release-condition size (minutes)
    python tools/buildbench.py -n 10 -n 50 --shape chain --no-rust
    python tools/buildbench.py -n 400 --results results.md
    python tools/buildbench.py --generate OUT -n 20 --shape wide   # only write the programs

Generates two programs of N modules each, in Snakehead and as a Rust twin (one crate, one
`mod` per module), and times on each:

- a clean build (the build directory removed first; Snakehead's includes its runtime module),
- a build with nothing changed,
- a function body edit (`helper_0` in `mod_0`),
- a method body edit in `mod_0` (`Walker0.score`),
- a method body edit of the base class in `core` (`Entity.base_score`, which `Entity.score`
  and `Runner_i.score` call: Snakehead takes `super()` only as `super().__init__()`),
- the front end alone (`snakehead check`, `cargo check`), after the builds.

Each module has two classes deriving from `core.Entity` and overriding `update` and `score`,
uses the frozen value type `core.Vec` with operators, a `dict[str, int]`, `list` fields and
five functions. `game.py` imports every module and runs them. Shapes:

- chain: `mod_i` also imports `helper_{i-1}` from `mod_{i-1}` (the import graph is a chain as
  deep as the program; the worst case for an incremental and a parallel build);
- wide: every module imports only `core` (shallow and broad, closer to a game).

Every edit appends `+ 0` to one expression, so the output does not change; the edits pile up
over the run (and over --repeat). The output of the snakehead build is checked against CPython's
once per program, and the Rust twin prints the same number.

The drafts behind COMPILER.md's first table were not kept in the tree, so these
programs are written again from its description: about 90 lines a module rather than 95, an
integer `Vec` (so that the Rust twin prints exactly what CPython prints), and the base-class
edit in `Entity.base_score`. Their numbers are comparable in kind, not to the second.

Rust is measured only when `cargo` is found (--no-rust skips it), in its debug and release
profiles. The times are wall-clock seconds; edits are the median of --repeat runs, clean builds
one run each. With --results FILE (a relative path is taken from snakehead/) the report, ending with
--note's paragraph, replaces the section between the markers `<!-- buildbench -->` and
`<!-- /buildbench -->` in FILE (appended when there are none; a BEGIN marker without its END is
replaced, with what follows it kept). The report's last column is decision 5's criterion for the
edit rows: under 1 s and faster than Rust's debug build ("n/a" when Rust was not measured).

Snakehead builds with its default number of parallel compiles (the cores, or SNAKEHEAD_JOBS) unless
--jobs N is given (passed as `-j N`). Run one at a time on a shared machine: a 400-module build
takes minutes.
"""
from __future__ import annotations

import argparse
import datetime
import os
import platform
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tests"))
from oracle import require_oracle  # noqa: E402

DEFAULT_SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
SHAPES = ("chain", "wide")
FRAMES = 12
BEGIN, END = "<!-- buildbench -->", "<!-- /buildbench -->"

# The edits: (step name, file stem, marker). Each edit inserts " + 0" before the marker comment
# at the end of one line of the file (`mod_0`, or `core`), so edits can pile up.
EDITS = [
    ("function body edit (`helper_0`)", "mod_0", "bench:function"),
    ("method body edit (`Walker0.score`, `mod_0`)", "mod_0", "bench:method"),
    ("method body edit (`Entity.base_score`, `core`)", "core", "bench:base"),
]


# ---------------------------------------------------------------------------------------------
# The Snakehead program


def py_core() -> str:
    return '''"""The generated program's base types (tools/buildbench.py)."""
from dataclasses import dataclass


@dataclass(frozen=True)
class Vec:
    x: int
    y: int

    def __add__(self, o: "Vec") -> "Vec":
        return Vec(self.x + o.x, self.y + o.y)

    def __sub__(self, o: "Vec") -> "Vec":
        return Vec(self.x - o.x, self.y - o.y)

    def scale(self, k: int) -> "Vec":
        return Vec(self.x * k, self.y * k)

    def dot(self, o: "Vec") -> int:
        return self.x * o.x + self.y * o.y


class Entity:
    def __init__(self, name: str, pos: Vec) -> None:
        self.name = name
        self.pos = pos
        self.hits: list[int] = []

    def update(self, t: int) -> None:
        self.pos = self.pos + Vec(1, 0)

    def score(self) -> int:
        return self.base_score()

    def base_score(self) -> int:
        return len(self.hits) + self.pos.x % 17  # bench:base
'''


def py_module(i: int, shape: str) -> str:
    chain = shape == "chain" and i > 0
    imports = "from core import Entity, Vec\n"
    if chain:
        imports += f"from mod_{i - 1} import helper_{i - 1}\n"
    extra = f"helper_{i - 1}(frames % 5)" if chain else "0"
    return f'''"""Module {i} of the generated program (tools/buildbench.py, {shape})."""
{imports}

class Walker{i}(Entity):
    def __init__(self, name: str, speed: int) -> None:
        super().__init__(name, Vec(0, {i % 9}))
        self.speed = speed
        self.trail: list[Vec] = []

    def update(self, t: int) -> None:
        step = Vec(self.speed, t % 3)
        self.pos = self.pos + step
        self.trail.append(self.pos)
        if t % 4 == 0:
            self.hits.append(t)

    def score(self) -> int:
        total = 0
        for p in self.trail:
            total += p.dot(Vec(1, 1)) % 7
        return total + len(self.hits)  # bench:method


class Runner{i}(Entity):
    def __init__(self, name: str) -> None:
        super().__init__(name, Vec({i % 7}, 0))
        self.tally: dict[str, int] = {{}}

    def update(self, t: int) -> None:
        key = "even" if t % 2 == 0 else "odd"
        self.tally[key] = self.tally.get(key, 0) + t
        self.pos = self.pos + Vec(2, 1).scale(t % 2)

    def score(self) -> int:
        total = self.base_score()
        for k in self.tally:
            total += self.tally[k] % 11
        return total


def helper_{i}(n: int) -> int:
    return n * 3 + {i % 5}  # bench:function


def mix_{i}(a: int, b: int) -> int:
    return (a * 31 + b) % 1000003


def clamp_{i}(v: int, lo: int, hi: int) -> int:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def total_{i}(xs: list[int]) -> int:
    s = 0
    for x in xs:
        s += clamp_{i}(x, 0, 100000)
    return s


def run_{i}(frames: int) -> int:
    es: list[Entity] = [Walker{i}("w{i}", 1 + {i % 3}), Runner{i}("r{i}")]
    for t in range(frames):
        for e in es:
            e.update(t)
    scores = [e.score() for e in es]
    return mix_{i}(total_{i}(scores), helper_{i}(frames) + {extra})
'''


def py_game(n: int) -> str:
    imports = "".join(f"from mod_{i} import run_{i}\n" for i in range(n))
    calls = "".join(f"    total = (total + run_{i}(FRAMES)) % 1000003\n" for i in range(n))
    return f'''"""The generated program's entry point: runs every module (tools/buildbench.py)."""
from typing import Final

{imports}
FRAMES: Final = {FRAMES}


def main() -> None:
    total = 0
{calls}    print(total)


if __name__ == "__main__":
    main()
'''


def write_snakehead(out: Path, n: int, shape: str) -> Path:
    out.mkdir(parents=True, exist_ok=True)
    (out / "core.py").write_text(py_core(), encoding="utf-8")
    for i in range(n):
        (out / f"mod_{i}.py").write_text(py_module(i, shape), encoding="utf-8")
    (out / "game.py").write_text(py_game(n), encoding="utf-8")
    return out / "game.py"


# ---------------------------------------------------------------------------------------------
# The Rust twin


def rs_core() -> str:
    return '''//! The generated program's base types (tools/buildbench.py).
use std::ops::{Add, Sub};

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Vec2 {
    pub x: i64,
    pub y: i64,
}

impl Vec2 {
    pub fn new(x: i64, y: i64) -> Self {
        Vec2 { x, y }
    }
    pub fn scale(self, k: i64) -> Self {
        Vec2::new(self.x * k, self.y * k)
    }
    pub fn dot(self, o: Vec2) -> i64 {
        self.x * o.x + self.y * o.y
    }
}

impl Add for Vec2 {
    type Output = Vec2;
    fn add(self, o: Vec2) -> Vec2 {
        Vec2::new(self.x + o.x, self.y + o.y)
    }
}

impl Sub for Vec2 {
    type Output = Vec2;
    fn sub(self, o: Vec2) -> Vec2 {
        Vec2::new(self.x - o.x, self.y - o.y)
    }
}

pub struct Base {
    pub name: String,
    pub pos: Vec2,
    pub hits: Vec<i64>,
}

impl Base {
    pub fn new(name: &str, pos: Vec2) -> Self {
        Base { name: name.to_string(), pos, hits: Vec::new() }
    }
}

/// `Entity.base_score` of the Python program.
pub fn base_score(b: &Base) -> i64 {
    b.hits.len() as i64 + b.pos.x % 17 // bench:base
}

pub trait Entity {
    fn base(&self) -> &Base;
    fn base_mut(&mut self) -> &mut Base;
    fn update(&mut self, _t: i64) {
        let b = self.base_mut();
        b.pos = b.pos + Vec2::new(1, 0);
    }
    fn score(&self) -> i64 {
        base_score(self.base())
    }
}
'''


def rs_module(i: int, shape: str) -> str:
    chain = shape == "chain" and i > 0
    imports = "use crate::common::{base_score, Base, Entity, Vec2};\nuse std::collections::HashMap;\n"
    if chain:
        imports += f"use crate::mod_{i - 1}::helper_{i - 1};\n"
    extra = f"helper_{i - 1}(frames % 5)" if chain else "0"
    return f'''//! Module {i} of the generated program (tools/buildbench.py, {shape}).
{imports}
pub struct Walker{i} {{
    base: Base,
    speed: i64,
    trail: Vec<Vec2>,
}}

impl Walker{i} {{
    pub fn new(name: &str, speed: i64) -> Self {{
        Walker{i} {{ base: Base::new(name, Vec2::new(0, {i % 9})), speed, trail: Vec::new() }}
    }}
}}

impl Entity for Walker{i} {{
    fn base(&self) -> &Base {{
        &self.base
    }}
    fn base_mut(&mut self) -> &mut Base {{
        &mut self.base
    }}
    fn update(&mut self, t: i64) {{
        let step = Vec2::new(self.speed, t % 3);
        self.base.pos = self.base.pos + step;
        self.trail.push(self.base.pos);
        if t % 4 == 0 {{
            self.base.hits.push(t);
        }}
    }}
    fn score(&self) -> i64 {{
        let mut total = 0;
        for p in &self.trail {{
            total += p.dot(Vec2::new(1, 1)) % 7;
        }}
        total + self.base.hits.len() as i64 // bench:method
    }}
}}

pub struct Runner{i} {{
    base: Base,
    tally: HashMap<String, i64>,
}}

impl Runner{i} {{
    pub fn new(name: &str) -> Self {{
        Runner{i} {{ base: Base::new(name, Vec2::new({i % 7}, 0)), tally: HashMap::new() }}
    }}
}}

impl Entity for Runner{i} {{
    fn base(&self) -> &Base {{
        &self.base
    }}
    fn base_mut(&mut self) -> &mut Base {{
        &mut self.base
    }}
    fn update(&mut self, t: i64) {{
        let key = if t % 2 == 0 {{ "even" }} else {{ "odd" }};
        *self.tally.entry(key.to_string()).or_insert(0) += t;
        self.base.pos = self.base.pos + Vec2::new(2, 1).scale(t % 2);
    }}
    fn score(&self) -> i64 {{
        let mut total = base_score(&self.base);
        for v in self.tally.values() {{
            total += v % 11;
        }}
        total
    }}
}}

pub fn helper_{i}(n: i64) -> i64 {{
    n * 3 + {i % 5} // bench:function
}}

pub fn mix_{i}(a: i64, b: i64) -> i64 {{
    (a * 31 + b) % 1000003
}}

pub fn clamp_{i}(v: i64, lo: i64, hi: i64) -> i64 {{
    if v < lo {{
        return lo;
    }}
    if v > hi {{
        return hi;
    }}
    v
}}

pub fn total_{i}(xs: &[i64]) -> i64 {{
    let mut s = 0;
    for &x in xs {{
        s += clamp_{i}(x, 0, 100000);
    }}
    s
}}

pub fn run_{i}(frames: i64) -> i64 {{
    let mut es: Vec<Box<dyn Entity>> =
        vec![Box::new(Walker{i}::new("w{i}", 1 + {i % 3})), Box::new(Runner{i}::new("r{i}"))];
    for t in 0..frames {{
        for e in es.iter_mut() {{
            e.update(t);
        }}
    }}
    let scores: Vec<i64> = es.iter().map(|e| e.score()).collect();
    mix_{i}(total_{i}(&scores), helper_{i}(frames) + {extra})
}}
'''


def rs_main(n: int) -> str:
    mods = "".join(f"mod mod_{i};\n" for i in range(n))
    calls = "".join(f"    total = (total + mod_{i}::run_{i}(FRAMES)) % 1000003;\n" for i in range(n))
    return f'''//! The generated program's entry point: runs every module (tools/buildbench.py).
#![allow(dead_code)]
mod common;
{mods}
const FRAMES: i64 = {FRAMES};

fn main() {{
    let mut total: i64 = 0;
{calls}    println!("{{}}", total);
}}
'''


def write_rust(out: Path, n: int, shape: str) -> Path:
    src = out / "src"
    src.mkdir(parents=True, exist_ok=True)
    (out / "Cargo.toml").write_text(
        '[package]\nname = "game"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n',
        encoding="utf-8")
    (src / "common.rs").write_text(rs_core(), encoding="utf-8")
    for i in range(n):
        (src / f"mod_{i}.rs").write_text(rs_module(i, shape), encoding="utf-8")
    (src / "main.rs").write_text(rs_main(n), encoding="utf-8")
    return out


# ---------------------------------------------------------------------------------------------
# Running and timing


def edit(path: Path, marker: str) -> None:
    """Insert ' + 0' before the marker comment (`# marker` or `// marker`) in path."""
    text = path.read_text(encoding="utf-8")
    new, count = re.subn(rf"(\s+)(#|//) {re.escape(marker)}\b", rf" + 0\1\2 {marker}", text)
    if count != 1:
        raise SystemExit(f"{path}: marker {marker!r} found {count} times")
    path.write_text(new, encoding="utf-8")


class BenchError(Exception):
    """A command that failed, or a program whose output is not the expected one."""


def timed(cmd: list[str], cwd: Path | None = None, env: dict[str, str] | None = None) -> tuple[float, str]:
    t0 = time.perf_counter()
    try:
        r = subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True)
    except OSError as e:
        raise BenchError(f"cannot run {' '.join(cmd)}: {e}") from e
    elapsed = time.perf_counter() - t0
    if r.returncode != 0:
        raise BenchError(f"failed ({r.returncode}): {' '.join(cmd)}\n{r.stdout}{r.stderr}")
    return elapsed, r.stdout


def output_of(cmd: list[str], cwd: Path | None = None, env: dict[str, str] | None = None) -> str:
    """Run a generated program: it must exit with 0 and print something."""
    out = timed(cmd, cwd=cwd, env=env)[1].strip()
    if not out:
        raise BenchError(f"no output: {' '.join(cmd)}")
    return out


@dataclass
class Row:
    """One step's times: Snakehead's (with the files it compiled again), Rust's debug and release."""
    step: str
    snakehead: list[float] = field(default_factory=list)
    files: int | None = None
    rust_debug: list[float] = field(default_factory=list)
    rust_release: list[float] = field(default_factory=list)


def lines_of(paths: list[Path]) -> int:
    return sum(len(p.read_text(encoding="utf-8").splitlines()) for p in paths)


class Snakehead:
    def __init__(self, exe: Path, cc: str, flags: list[str]) -> None:
        self.exe = exe
        self.cc = cc
        self.flags = flags
        self.env = {k: v for k, v in os.environ.items() if k not in ("SNAKEHEADPATH",)}

    def build(self, src: Path, out: Path) -> tuple[float, int, str]:
        """Build; return the time, the files compiled again (--explain) and the executable."""
        elapsed, stdout = timed([str(self.exe), "build", str(src), "--cc", self.cc, "--build-dir", str(out),
                                 "-v", *self.flags], env=self.env)
        lines = stdout.strip().splitlines()
        # the program's files (the runtime's, "compile (runtime) ...", are built once per directory)
        files = sum(1 for ln in lines if ln.startswith("compile ") and not ln.startswith("compile (runtime) "))
        if not lines:
            raise BenchError(f"snakehead build {src}: no executable named on stdout")
        return elapsed, files, lines[-1]

    def check(self, src: Path) -> float:
        return timed([str(self.exe), "check", str(src), "-X", "no-ast-compare"], env=self.env)[0]


def bench_snakehead(snakehead: Snakehead, work: Path, n: int, shape: str, repeat: int,
                rows: dict[str, Row]) -> tuple[int, str]:
    src = write_snakehead(work / "snakehead", n, shape)
    out = work / "snakehead-build"
    shutil.rmtree(out, ignore_errors=True)
    nlines = lines_of(sorted((work / "snakehead").glob("*.py")))
    say(f"snakehead {shape} {n}: clean build ({nlines} lines)")
    t, files, exe = snakehead.build(src, out)
    rows["clean"].snakehead.append(t)
    rows["clean"].files = files
    got = output_of([exe])
    py_env = {**snakehead.env, "PYTHONDONTWRITEBYTECODE": "1"}
    want = output_of([sys.executable, str(src)], cwd=src.parent, env=py_env)
    if got != want:
        raise BenchError(f"snakehead {shape} {n}: output {got!r}, CPython {want!r}")
    for _ in range(repeat):
        t, files, _exe = snakehead.build(src, out)
        rows["nothing"].snakehead.append(t)
        rows["nothing"].files = files
    for step, stem, marker in EDITS:
        say(f"snakehead {shape} {n}: {step}")
        for _ in range(repeat):
            edit(src.parent / f"{stem}.py", marker)
            t, files, _exe = snakehead.build(src, out)
            if files < 1:
                # an edit that compiles nothing measures a no-op (say, `+ 0` folded away)
                raise BenchError(f"snakehead {shape} {n}: {step} compiled nothing")
            rows[step].snakehead.append(t)
            rows[step].files = files
    for _ in range(repeat):
        rows["check"].snakehead.append(snakehead.check(src))
    return nlines, got


def bench_rust(cargo: str, work: Path, n: int, shape: str, repeat: int, rows: dict[str, Row],
               want: str) -> None:
    crate = write_rust(work / "rust", n, shape)
    target = work / "rust-target"
    shutil.rmtree(target, ignore_errors=True)
    env = {**os.environ, "CARGO_TARGET_DIR": str(target)}
    for profile, attr in (("dev", "rust_debug"), ("release", "rust_release")):
        flags = ["--release"] if profile == "release" else []
        say(f"rust {shape} {n}: {profile}")
        t = timed([cargo, "build", "-q", *flags], cwd=crate, env=env)[0]
        getattr(rows["clean"], attr).append(t)
        exe = target / ("release" if profile == "release" else "debug") / ("game" + (".exe" if os.name == "nt" else ""))
        got = output_of([str(exe)])
        if got != want:
            raise BenchError(f"rust {shape} {n}: output {got!r}, snakehead and CPython {want!r}")
        for _ in range(repeat):
            getattr(rows["nothing"], attr).append(timed([cargo, "build", "-q", *flags], cwd=crate, env=env)[0])
        for step, stem, marker in EDITS:
            file = crate / "src" / ("common.rs" if stem == "core" else f"{stem}.rs")
            for _ in range(repeat):
                edit(file, marker)
                getattr(rows[step], attr).append(timed([cargo, "build", "-q", *flags], cwd=crate, env=env)[0])
    # A full check every time, as `snakehead check` is: main.rs touched so that cargo runs the front
    # end again, and no incremental state so that the second check is not a cheaper one.
    check_env = {**env, "CARGO_INCREMENTAL": "0"}
    for _ in range(repeat):
        main_rs = crate / "src" / "main.rs"
        main_rs.write_text(main_rs.read_text(encoding="utf-8") + "\n", encoding="utf-8")
        rows["check"].rust_debug.append(timed([cargo, "check", "-q"], cwd=crate, env=check_env)[0])


def say(msg: str) -> None:
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", file=sys.stderr, flush=True)


# ---------------------------------------------------------------------------------------------
# The report


def fmt(ts: list[float]) -> str:
    if not ts:
        return ""
    m = statistics.median(ts)
    return f"{m:.2f}" if m < 10 else f"{m:.1f}"


EDIT_STEPS = {step for step, _stem, _marker in EDITS}


def verdict(row: Row) -> str:
    """Decision 5's criterion for an edit row: under 1 s and faster than Rust's debug build;
    "n/a" without a Rust time to compare with."""
    if row.step not in EDIT_STEPS or not row.snakehead:
        return ""
    if not row.rust_debug:
        return "n/a"
    t = statistics.median(row.snakehead)
    return "yes" if t < 1.0 and t < statistics.median(row.rust_debug) else "no"


def table(n: int, shape: str, nlines: int, rows: dict[str, Row], rust: bool) -> list[str]:
    head = f"| {shape} program, {n} modules, {nlines} lines | snakehead | files compiled |"
    sep = "|---|---|---|"
    if rust:
        head += " Rust debug | Rust release |"
        sep += "---|---|"
    head += " < 1 s and < Rust debug |"
    sep += "---|"
    out = [head, sep]
    for row in rows.values():
        line = f"| {row.step} | {fmt(row.snakehead)} | {'' if row.files is None else row.files} |"
        if rust:
            line += f" {fmt(row.rust_debug)} | {fmt(row.rust_release)} |"
        line += f" {verdict(row)} |"
        out.append(line)
    return out


def profile_of(flags: list[str]) -> str:
    if "--release" in flags:
        return "release"
    if "--profile=dev" in flags:
        return "dev"
    return "the driver's default (no profile flag passed)"


def tool_version(cmd: list[str]) -> str:
    try:
        r = subprocess.run(cmd, capture_output=True, text=True)
    except OSError:
        return "not found"
    first = (r.stdout or r.stderr).strip().splitlines()
    return first[0] if first else "unknown"


def git_head() -> str:
    r = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "--short", "HEAD"], capture_output=True, text=True)
    return r.stdout.strip() or "unknown"


def cxx_of(cc: str) -> str:
    if cc.startswith("clang="):
        return cc.split("=", 1)[1]
    return {"clang": "clang++", "gcc": "g++"}.get(cc.split("=", 1)[0], cc)


def write_results(path: Path, report: str) -> None:
    block = f"{BEGIN}\n{report.rstrip()}\n{END}\n"
    text = path.read_text(encoding="utf-8") if path.exists() else ""
    start = text.find(BEGIN)
    stop = text.find(END, start + len(BEGIN)) if start >= 0 else -1
    if start >= 0:
        # the section, or a BEGIN marker alone (its END lost): replaced, what follows kept
        head = text[:start]
        tail = text[(stop + len(END) if stop >= 0 else start + len(BEGIN)):].lstrip("\n")
        text = head + block + ("\n" + tail if tail else "")
    else:
        text = text.rstrip("\n") + ("\n\n" if text else "") + block
    path.write_text(text, encoding="utf-8")


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("-n", type=int, action="append", metavar="MODULES",
                    help="module count (repeatable; default 100; 400 is the release-condition size)")
    ap.add_argument("--shape", choices=SHAPES, action="append", help="chain or wide (repeatable; default both)")
    ap.add_argument("--snakehead", type=Path, default=DEFAULT_SNAKEHEAD, help="the snakehead executable")
    ap.add_argument("--cc", default="clang", help="snakehead build --cc (default clang)")
    ap.add_argument("--jobs", "-j", type=int, metavar="N",
                    help="snakehead build -j N: parallel compiles (default: snakehead's own, the cores or SNAKEHEAD_JOBS)")
    ap.add_argument("--snakehead-flag", action="append", default=[], metavar="FLAG",
                    help="pass FLAG to snakehead build (repeatable, e.g. --snakehead-flag=--release once profiles exist)")
    ap.add_argument("--cargo", default=shutil.which("cargo"), help="cargo (default: found on PATH)")
    ap.add_argument("--no-rust", action="store_true", help="skip the Rust twin")
    ap.add_argument("--repeat", type=int, default=1, help="runs of each edit and no-op build (median)")
    ap.add_argument("--work", type=Path, help="work here (kept) instead of a temporary directory")
    ap.add_argument("--results", type=Path,
                    help="write the report into this Markdown file (a relative path is taken from snakehead/)")
    ap.add_argument("--note", default="", help="a paragraph to end the report with (what the run shows)")
    ap.add_argument("--generate", type=Path, metavar="OUT",
                    help="only write the programs to OUT/<shape>-<n>/{snakehead,rust} and stop")
    args = ap.parse_args()
    require_oracle("tools/buildbench.py")
    sizes = args.n or [100]
    shapes = args.shape or list(SHAPES)

    if args.generate:
        for shape in shapes:
            for n in sizes:
                d = args.generate / f"{shape}-{n}"
                write_snakehead(d / "snakehead", n, shape)
                write_rust(d / "rust", n, shape)
                print(d)
        return 0

    if not args.snakehead.exists():
        raise SystemExit(f"no snakehead executable at {args.snakehead} (dune build, or --snakehead)")
    rust = bool(args.cargo) and not args.no_rust
    flags = args.snakehead_flag + (["-j", str(args.jobs)] if args.jobs else [])
    snakehead = Snakehead(args.snakehead, args.cc, flags)
    base = args.work or Path(tempfile.mkdtemp(prefix="snakehead_buildbench_"))
    machine = f"{platform.system()} {platform.machine()}, {os.cpu_count()} logical cores"
    report = [
        f"## Build speed ({datetime.date.today().isoformat()}, tools/buildbench.py)",
        "",
        f"{machine}; snakehead at {git_head()} with `--cc {args.cc}`"
        + (f" {' '.join(flags)}" if flags else "")
        + f" ({tool_version([cxx_of(args.cc), '--version'])}), profile: {profile_of(args.snakehead_flag)}"
        + (f"; {tool_version([args.cargo, '--version'])}" if rust else "; Rust not measured")
        + f". Wall-clock seconds; clean builds one run, the other rows the median of {args.repeat}."
        " A snakehead clean build includes the runtime module. \"files compiled\" is what"
        " `snakehead build --explain` lists for the last run of the row. The check row is"
        " `snakehead check -X no-ast-compare` against a full `cargo check` (`main.rs` touched,"
        " `CARGO_INCREMENTAL=0`). The last column is decision 5's criterion for the edit rows"
        " (it is held at 400 modules in the `dev` profile).",
        "",
    ]
    try:
        for shape in shapes:
            for n in sizes:
                work = base / f"{shape}-{n}"
                shutil.rmtree(work, ignore_errors=True)
                rows = {k: Row(k) for k in ("clean", "nothing")}
                rows["clean"].step = "clean build"
                rows["nothing"].step = "nothing changed"
                for step, _stem, _marker in EDITS:
                    rows[step] = Row(step)
                rows["check"] = Row("check only (`snakehead check`, `cargo check`)")
                try:
                    nlines, output = bench_snakehead(snakehead, work, n, shape, args.repeat, rows)
                except BenchError as e:
                    raise SystemExit(str(e)) from e
                rust_failed = ""
                if rust:
                    try:
                        bench_rust(args.cargo, work, n, shape, args.repeat, rows, output)
                    except BenchError as e:
                        # keep Snakehead's numbers: the Rust columns stay partial, and the report says why
                        rust_failed = str(e).splitlines()[0]
                        say(f"rust {shape} {n}: {e}")
                lines = table(n, shape, nlines, rows, rust)
                if rust_failed:
                    lines.append(f"\nRust failed, its columns are incomplete: {rust_failed}")
                report += lines + [""]
                say("\n" + "\n".join(lines))
    finally:
        if not args.work:
            shutil.rmtree(base, ignore_errors=True)
    if args.note:
        report += [args.note, ""]
    text = "\n".join(report)
    if args.results:
        results = args.results if args.results.is_absolute() else ROOT / args.results
        write_results(results, text)
        say(f"wrote {results}")
    else:
        print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
