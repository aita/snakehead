# SPDX-License-Identifier: MIT
"""duum, a Doom engine in Python without type hints: Snakehead beside CPython and PyPy.

    python bench/duum/measure.py [--frames 600] [--runs 3] [--no-check] [--json FILE]
                                 [--engines NAME ...] [--tree DIR] [--before DIR]

duum (https://github.com/hmofet/duum, 3,400 lines of engine and 200 of rasteriser that import only
struct and math) at a pinned commit, and Freedoom's levels, are fetched into a cache outside the
repository (bench/fetch.py) and checked by their hashes. Its files are built as they are, byte for byte, with
--mode=python; this directory adds the platform they ask for (uno.py: a file, a clock and keys, no
window), the input (script.py) and the program (replay.py).

Every engine first gives a CRC-32 of the picture and one of the game's state for 1200 frames of the input
and for 54 still views of nine levels; all must be what CPython 3.14 gave (REFERENCE), CPython's too.
Then they take turns at the first --frames frames, at 320x200, and the fastest run of each counts.
The time is the program's own, loading left out. --before measures a second checkout of Snakehead in the
same turns. `no-bigint` is Snakehead with int = "native" (ints of 64 bits that wrap), `VM with JIT` and `VM` the
register VM. A second table has what the program costs to compile: the compiler's own time, and sizes. PyPy is PYPY, or pypy3 on PATH; CPython is the
interpreter that runs this script.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "bench"))
import fetch  # noqa: E402
import originals  # noqa: E402

OUT = ROOT / "build" / "duum"
URL = "https://github.com/hmofet/duum"
COMMIT = "4eac9d5a7214e9cbe3c309d8f279153c60a62cbd"
DATA = "https://github.com/freedoom/freedoom/releases/download/v0.13.0/freedoom-0.13.0.zip"
DATA_SHA256 = "3f9b264f3e3ce503b4fb7f6bdcb1f419d93c7b546f4df3e874dd878db9688f59"
WAD = "freedoom-0.13.0/freedoom1.wad"
FRAMES = 1200   # of script.py
# the SHA-256 of what replay.py prints under CPython 3.14
COSTS = ["the compiler alone, seconds, the fastest of three", "engine.py's C++, KB", "engine.py's machine code, KB", "the whole program's, KB"]
REFERENCE = {"play": "cc179eafae6ae1cbf47e3ce31062e3fcad195ee68f5bc23b3ab4474bec1734c8", "views": "139ffd15d64af972382c33309101dd8e29204c427d227f24a030ed08d77c83a4"}
ENGINES = ["Snakehead", "before", "no-bigint", "VM with JIT", "VM", "CPython", "PyPy"]


class Failed(Exception):
    """An engine that does not run the program, and why."""


def run(cmd: list[str], engine: str = "") -> str:
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=ROOT, env=fetch.environment(engine))
    if r.returncode != 0:
        lines = [x for x in (r.stderr or r.stdout).splitlines() if x.strip()]
        raise Failed(next((x for x in lines if "error:" in x), lines[-1] if lines else f"exit status {r.returncode}").replace(str(ROOT) + os.sep, ""))
    return r.stdout


def program() -> tuple[Path, Path]:
    """replay.py beside duum's own files, and the WAD."""
    duum = fetch.checkout(URL, COMMIT)
    source = OUT / "source"
    shutil.rmtree(source, ignore_errors=True)
    (source / "duum").mkdir(parents=True)
    for name in ("__init__.py", "engine.py", "hostapi.py", "raster.py"):
        shutil.copyfile(duum / "duum" / name, source / "duum" / name)
    for name in ("replay.py", "script.py", "uno.py"):
        shutil.copyfile(HERE / name, source / name)
    archive = fetch.download(DATA, DATA_SHA256)
    wad = archive.with_suffix(".wad")
    with zipfile.ZipFile(archive) as z:
        if not wad.exists() or wad.stat().st_size != z.getinfo(WAD).file_size:
            wad.write_bytes(z.read(WAD))
    return source / "replay.py", wad


def cost(build: fetch.Snakehead, replay: Path, made: Path) -> dict[str, float]:
    """What the program costs to compile. The engine's machine code is clang's for its module alone, before the link inlines more."""
    out = OUT / "cpp"
    seconds = []
    for _ in range(3):
        began = time.perf_counter()
        run([str(build.exe), "emit", "cpp", str(replay), "--mode=python", "-X", f"runtime={str(build.tree / "runtime")}", "-o", str(out)])
        seconds.append(time.perf_counter() - began)
    code = out / "engine.o"
    run(["clang++", "-O2", "-c", "-x", "ir", str(made / "duum.engine.o"), "-o", str(code)])
    return dict(zip(COSTS, (min(seconds), (made / "duum.engine.cpp").stat().st_size, text_size(code), text_size(made / "replay.exe"))))


def text_size(path: Path) -> int:
    """The bytes of a file's code and constants, as `size` counts them."""
    return int(run(["size", str(path)]).splitlines()[1].split()[0])


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--engines", nargs="+", metavar="NAME", choices=ENGINES, default=ENGINES)
    ap.add_argument("--frames", type=int, default=600, help=f"at most {FRAMES} (default 600)")
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--no-check", action="store_true", help="only the times")
    ap.add_argument("--json", type=Path, help="also write the figures here")
    ap.add_argument("--tree", type=Path, default=ROOT, help="the checkout of Snakehead to measure (default: this one)")
    ap.add_argument("--before", type=Path, help="another checkout, measured in the same turns")
    a = ap.parse_args()
    originals.check("bench/duum/")
    if not 1 <= a.frames <= FRAMES:
        ap.error(f"--frames is 1 to {FRAMES}")
    replay, wad = program()
    commands: dict[str, list[str]] = {}
    failed: dict[str, str] = {}
    trees = {e: a.before if e == "before" else a.tree for e in a.engines if e in fetch.WAYS and (e != "before" or a.before)}
    builds = {e: fetch.Snakehead(t, e, ("zlib",)) for e, t in trees.items()}
    for e in a.engines:
        if e == "CPython":
            commands[e] = [sys.executable, "-B", str(replay)]
        elif e == "PyPy":
            if fetch.pypy() is not None:
                commands[e] = [fetch.pypy() or "", "-B", str(replay)]
        elif e in builds:
            out = OUT / e.lower().replace(" ", "-")
            try:
                run(builds[e].build(replay, out, "--mode=python"))
                commands[e] = builds[e].command(replay, out)
                run([*commands[e], str(wad), "bench", "1"], e)
            except Failed as why:
                commands.pop(e, None)
                failed[e] = str(why)
    wrong: set[str] = set()
    if not a.no_check:
        jobs = [(e, what) for e in commands for what in REFERENCE]
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            outputs = list(pool.map(lambda j: run([*commands[j[0]], str(wad), j[1], str(FRAMES)], j[0]), jobs))
        for (e, what), out in zip(jobs, outputs):
            if hashlib.sha256(out.encode()).hexdigest() != REFERENCE[what]:
                print(f"{e}: the pictures or the state of `{what}` are not the reference's")
                wrong.add(e)
    fps: dict[str, list[float]] = {e: [] for e in commands}
    for _ in range(a.runs):
        for e, cmd in commands.items():
            found = re.search(r"in ([\d.]+) s", run([*cmd, str(wad), "bench", str(a.frames)], e))
            assert found
            fps[e].append(a.frames / float(found[1]))
    checked = "not checked" if a.no_check else f"WRONG for {', '.join(sorted(wrong))}" if wrong else f"{FRAMES} frames and 54 views as the reference"
    for e in ("Snakehead", "before"):
        if e in trees:
            print(f"{e}: {fetch.version(trees[e])}. ", end="")
    print(f"{fetch.machine()}. duum {COMMIT[:12]}, Freedoom 0.13.0 E1M1, 320x200, {a.frames} frames; pictures and state: {checked}.\n")
    print("| engine | frames a second, the fastest run | all runs |\n|---|---:|---|")
    for e, runs in fps.items():
        print(f"| {e} | {max(runs):.1f} | {', '.join(f'{x:.1f}' for x in runs)} |")
    for e, reason in failed.items():
        print(f"| {e} | fails | {reason} |")
    costs = {e: cost(builds[e], replay, Path(commands[e][0]).parent) for e in ("Snakehead", "before") if e in commands}
    if costs:
        print("\n| compiled | " + " | ".join(costs) + " |\n|---" + "|---:" * len(costs) + "|")
        for what in COSTS:
            print(f"| {what} | " + " | ".join(f"{c[what]:.2f}" if what == COSTS[0] else f"{c[what] / 1000:,.0f}" for c in costs.values()) + " |")
    if a.json:
        a.json.write_text(json.dumps({"machine": fetch.machine(), "versions": {e: fetch.version(t) for e, t in trees.items()}, "costs": costs, "commit": COMMIT, "frames": a.frames, "same": None if a.no_check else sorted(set(commands) - wrong),
                                      "fps": fps}, indent=1) + "\n")
    return int(bool(wrong))


if __name__ == "__main__":
    sys.exit(main())
