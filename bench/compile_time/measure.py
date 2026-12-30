# SPDX-License-Identifier: MIT
"""How long Snakehead, Go and Rust take to compile one program, by its size.

    python bench/compile_time/measure.py [--sizes 1000 10000 ...] [--tree DIR] [--limit 600] [--json FILE] [--only NAME ...]
                                           [--commands check vm dev release]

generate.py writes the program. A clean build has the runtime and the standard library compiled already, as they are
after the first program on a machine: Snakehead's and Go's caches are warmed by another program, and Rust's standard
library comes compiled. `edit` is the same build again after one line in a function of the middle module has changed.
Every command is run once. A command that takes longer than --limit seconds is stopped,
and not run for larger sizes; after such a `check` nothing more of its kind is run.
The memory is that of the largest single process. The stages are those of --timings, seconds of the clock.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "bench"))
import fetch  # noqa: E402

HERE = Path(__file__).resolve().parent
OUT = ROOT / "build" / "compile_time"
SIZES = [1000, 10000, 50000, 100000]
STAGE = re.compile(r"^  (\w[\w ]*?) +(\d+\.\d+)(?:  \((.*)\))?$", re.M)


class Slow(Exception):
    pass


def run(command: list[str], cwd: Path, limit: float, env: dict[str, str]) -> tuple[float, float, str]:
    """Seconds, MB of the largest process, and what it printed."""
    note = OUT / "peak"
    began = time.perf_counter()
    try:
        r = subprocess.run(["/usr/bin/time", "-f", "%M", "-o", str(note), "timeout", str(limit), *command], cwd=cwd, env={**os.environ, **env},
                           capture_output=True, text=True, errors="replace")
    except OSError as e:
        sys.exit(str(e))
    took = time.perf_counter() - began
    if took >= limit:
        raise Slow
    if r.returncode != 0:
        raise RuntimeError((r.stdout + r.stderr)[-600:])
    return took, int(note.read_text().split()[-1]) / 1024, r.stdout + r.stderr


def edit(file: Path) -> None:
    text = file.read_text()
    old, new = ("997", "991") if "997" in text else ("991", "997")
    file.write_text(text.replace(old, new, 1))


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sizes", nargs="+", type=int, default=SIZES)
    ap.add_argument("--tree", type=Path, default=ROOT, help="the checkout of Snakehead to measure (default: this one)")
    ap.add_argument("--limit", type=float, default=600)
    ap.add_argument("--only", nargs="+", choices=["typed", "untyped", "go", "rust"], default=["typed", "untyped", "go", "rust"])
    ap.add_argument("--commands", nargs="+", choices=["check", "vm", "dev", "release"], default=["check", "vm", "dev", "release"])
    ap.add_argument("--json", type=Path)
    a = ap.parse_args()
    exe = str(a.tree / "_build/default/compiler/ocaml/src/cli/main.exe")
    shutil.rmtree(OUT, ignore_errors=True)
    OUT.mkdir(parents=True)
    warmed = OUT / "warmed"   # (each clean build gets a copy)
    figures: list[dict[str, object]] = []
    slow: set[tuple[str, str]] = set()
    print(f"Snakehead {fetch.version(a.tree)}. {fetch.machine()}.", flush=True)

    def commands(kind: str, out: Path) -> dict[str, tuple[list[str], Path | None]]:
        """By name: the command, and what an edit is made in for the second run of it."""
        tree = ["--runtime", str(a.tree / "runtime")] + (["--dynamic"] if kind == "untyped" else [])
        build = [exe, "build", "program.py", "--cc", "clang", "--timings", *tree, "-o", str(out)]
        if kind == "go":
            return {"check": (["go", "vet", "./..."], None), "dev": (["go", "build", "-o", str(out / "program"), "."], out)}
        if kind == "rust":
            return {"check": (["cargo", "check", "-q", "--offline"], out), "dev": (["cargo", "build", "-q", "--offline"], out),
                    "release": (["cargo", "build", "-q", "--offline", "--release"], out)}
        return {"check": ([exe, "check", "program.py", *tree], None),
                "vm": ([exe, "build", "program.py", "--kind=bytecode", *tree, "-o", str(out)], None),
                "dev": (build, out), "release": ([*build, "--release"], out)}

    def caches(root: Path) -> dict[str, str]:
        return {"SNAKEHEAD_CACHE_DIR": str(root / "snakehead"), "GOCACHE": str(root / "go")}

    def measure(size: int, kind: str, warm: bool = False) -> None:
        where = OUT / ("warm" if warm else str(size))
        source, out = where / kind, where / "out" / kind
        out.mkdir(parents=True, exist_ok=True)
        count = len(list(source.rglob("part*.*")))
        middle = next(iter(sorted(source.rglob(f"part{count // 2}.*"))), None) or next(iter(source.rglob("part0.*")))
        for name, (command, edited) in commands(kind, out).items():
            if name not in a.commands:
                continue
            env = caches(warmed)
            if not warm:
                env = caches(OUT / "cache" / f"{size}-{kind}-{name}")
                if kind != "rust":
                    shutil.copytree(warmed, OUT / "cache" / f"{size}-{kind}-{name}")
            for step in ("clean", "edit") if edited else ("clean",):
                if (kind, name) in slow or (kind, "check") in slow:
                    continue
                if step == "edit":
                    edit(middle)
                try:
                    seconds, memory, text = run(command, source, a.limit, env)
                except Slow:
                    slow.add((kind, name))
                    print(f"{size} {kind} {name} {step}: more than {a.limit:.0f} s", flush=True)
                    continue
                except RuntimeError as e:
                    slow.add((kind, name))
                    print(f"{size} {kind} {name} {step}: fails: {e}", flush=True)
                    continue
                if warm:
                    continue
                stages = {s: float(t) for s, t, _ in STAGE.findall(text)}
                figures.append({"size": size, "kind": kind, "command": name, "step": step, "seconds": seconds, "MB": memory, "stages": stages})
                print(f"{size} {kind} {name} {step}: {seconds:.2f} s, {memory:.0f} MB "
                      + " ".join(f"{s}={t:.2f}" for s, t in stages.items() if t >= 0.05), flush=True)
                if a.json:
                    a.json.write_text(json.dumps({"machine": fetch.machine(), "version": fetch.version(a.tree), "figures": figures}, indent=1) + "\n")

    subprocess.run([sys.executable, str(HERE / "generate.py"), "1", str(OUT / "warm")], check=True)
    for kind in a.only:
        measure(1, kind, warm=True)
    for size in a.sizes:
        subprocess.run([sys.executable, str(HERE / "generate.py"), str(size), str(OUT / str(size))], check=True)
        for kind in a.only:
            measure(size, kind)
    return 0


if __name__ == "__main__":
    sys.exit(main())
