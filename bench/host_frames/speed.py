# SPDX-License-Identifier: MIT
"""The speed check: instructions a frame of this directory's loads, against stored figures.

    python bench/host_frames/speed.py [LOAD ...]           # the check: fails where a load got slower
    python bench/host_frames/speed.py --update [LOAD ...]  # stores what it counts as the figures
    python bench/host_frames/speed.py --time               # the median frame's time too (not checked)
    python bench/host_frames/speed.py --release-tree DIR   # counts the release's own figures again:
                                                           # DIR, a checkout of it, compiler built

Each load is a script a C++ host drives frame by frame (drive.inc), built as a host ships it: the
release profile, the module form, the default options. Its output must be CPython's. Instructions
are counted by valgrind, which repeats from run to run and hardly depends on the machine, where a
time on a shared one moves by a tenth: a run of 60 frames less a run of 20, so that the start and the
set-up do not count. figures.json holds what the last accepted change counted ("now") and what the
release before counted ("release"), both with clang 18 on Linux x86-64; a load over its figure by more
than TOLERANCE fails, one under it by as much is worth an --update. The table says how each stands
against the release: what a change to the figures is judged by.

Each load is counted again in five forms with threads (`lcg+threads`), made from its text here, for what
threads cost a program's single-threaded work. They differ by what a second thread could reach:

    +threads   it imports threading; its data is reached from no module variable
    +global    a module variable holds the World as well, so all of it is published; no thread is started
    +started   as +global, and a second thread was started and has ended before the first frame
    +held      the second thread was given the World and has read it, so that all of it is shared
    +alive     as +held, but the second thread is still there, waiting, so that each change takes its lock

The table's last column gives them against the plain load.

Needs the compiler (dune build), clang++ and lld 18, valgrind, CPython 3.14.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(ROOT / "bench"))
import originals  # noqa: E402
FIGURES = HERE / "figures.json"
PLAIN = ("lcg", "entities", "tiles", "churn", "pool")
FORMS = ("threads", "global", "started", "held", "alive")
LOADS = (*PLAIN, *(f"{load}+{form}" for form in FORMS for load in PLAIN))
SETUP = "def setup() -> World:\n    return "
FRAMES = (20, 60)
TOLERANCE = 0.03


def must(cmd: list[str], cwd: Path = ROOT) -> subprocess.CompletedProcess[str]:
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=cwd)
    if r.returncode != 0:
        raise SystemExit(f"{' '.join(cmd)}: exit status {r.returncode}\n{(r.stdout + r.stderr)[-3000:]}")
    return r


def sources(load: str) -> tuple[str, Path]:
    """The load's module and the directory of its files: this one, or one made for its form with threads."""
    name, _, form = load.partition("+")
    if not form:
        return name, HERE
    out = ROOT / "build" / "host_frames" / f"{form}-sources" / name
    out.mkdir(parents=True, exist_ok=True)
    for f in (f"{name}.toml", f"{name}_run.cpp", "drive.inc", "rng.py", "run.py"):
        shutil.copyfile(HERE / f, out / f)
    # (the modules' own statements, which a plain load has none of)
    drive = (out / "drive.inc").read_text(encoding="utf-8")
    entered = "    snakehead::Handle<LOAD::World*> world;\n"
    assert entered in drive
    (out / "drive.inc").write_text(drive.replace(entered, f"    if (snakehead::guarded_call([] {{ LOAD::snk_h_start(); }}))\n        std::exit(3);\n{entered}"),
                                   encoding="utf-8")
    text = (HERE / f"{name}.py").read_text(encoding="utf-8")
    head, setup, made = text.partition(SETUP)
    head = head.replace("from __future__ import annotations\n", "from __future__ import annotations\n\nimport threading\n", 1)
    if not setup or "import threading" not in head:
        raise SystemExit(f"{name}.py: no setup() to change")
    made, _, rest = made.partition("\n")
    if form == "threads":
        head += "UNUSED = threading.Lock()\n\n\n"
        body = f"    return {made}\n"
    elif form in ("held", "alive"):
        stays = form == "alive"
        head += "SEEN: list[int] = []\nLOOKED = threading.Event()\nDONE = threading.Event()\n\n\ndef look(w: World) -> None:\n    SEEN.append(count_up(w))\n    LOOKED.set()\n"
        head += "    DONE.wait()\n\n\n" if stays else "\n\n"
        body = f"    w = {made}\n    t = threading.Thread(target=look, args=(w,))\n    t.start()\n    {'LOOKED.wait()' if stays else 't.join()'}\n    return w\n"
        # (the second thread ends with the run's report, or the process would wait for it)
        rest = rest.replace("def report(w: World)", "def count_up(w: World)") + "\n\ndef report(w: World) -> int:\n    DONE.set()\n    return count_up(w)\n"
    else:
        head += "KEPT: World | None = None\n\n\ndef idle() -> None:\n    pass\n\n\n"
        start = "    t = threading.Thread(target=idle)\n    t.start()\n    t.join()\n" if form == "started" else ""
        body = f"    global KEPT\n{start}    w = {made}\n    KEPT = w\n    return w\n"
    (out / f"{name}.py").write_text(f"{head}def setup() -> World:\n{body}{rest}", encoding="utf-8")
    return name, out


def build(load: str, tree: Path, label: str) -> Path:
    out = ROOT / "build" / "host_frames" / f"{load}-{label}"
    load, here = sources(load)
    # (up to 0.2.6 the compiler was in compiler/bin)
    places = [tree / "_build/default/compiler" / place / "main.exe" for place in ("ocaml/src/cli", "bin")]
    new = (tree / "compiler/ocaml/src/cli/commands.ml").exists()   # (the command line of 0.5)
    must([str(next((p for p in places if p.exists()), places[0])), "build", str(here / f"{load}.py"), "--manifest-path" if new else "--project", str(here / f"{load}.toml"),
          "--cc", "clang", "--release", *(["--config=build.cxx-modules=true", '--config=profile.release.debug="none"', "--build-dir"] if new else ["--modules", "--no-debug", "-o"]), str(out)], cwd=tree)
    return sorted(out.glob(f"*-release/{load}.exe"))[0]


def count(exe: Path, frames: int) -> tuple[int, str]:
    r = must(["valgrind", "--tool=cachegrind", "--cache-sim=no", "--cachegrind-out-file=/dev/null", str(exe), str(frames)])
    found = re.search(r"I\s+refs:\s+([\d,]+)", r.stderr)
    assert found, r.stderr
    return int(found[1].replace(",", "")), r.stdout


def measure(load: str, tree: Path, label: str) -> tuple[Path, int]:
    """The load's program and its instructions a frame."""
    exe = build(load, tree, label)
    (few, _), (many, output) = count(exe, FRAMES[0]), count(exe, FRAMES[1])
    name, here = sources(load)
    want = must([sys.executable, "run.py", name, str(FRAMES[1])], cwd=here).stdout
    if output != want:
        raise SystemExit(f"{load}: the output is not CPython's: {output!r}, not {want!r}")
    return exe, (many - few) // (FRAMES[1] - FRAMES[0])


def frame_time(exe: Path) -> str:
    """The median frame in microseconds, the best of 3 runs at each of 8 positions of the stack, their median:
    where the stack starts (the environment's length moves it) changes a loop's time by a quarter."""
    def at(pad: int) -> float:
        runs = [subprocess.run([str(exe), "300", "time"], capture_output=True, text=True, check=True, env={**os.environ, "SNK_PAD": "x" * (16 * pad + 1)})
                for _ in range(3)]
        return min(float(re.findall(r"([0-9.]+) us", r.stderr)[-1]) for r in runs)
    return f"{statistics.median(at(pad) for pad in range(8)):.1f}"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("loads", nargs="*", metavar="LOAD", help=", ".join(LOADS))
    ap.add_argument("--update", action="store_true", help="store the counts as the figures")
    ap.add_argument("--release-tree", type=Path, metavar="DIR", help="count and store the release's figures")
    ap.add_argument("--time", action="store_true", help="time the frames too")
    ap.add_argument("-j", type=int, default=2)
    args = ap.parse_args()
    originals.check("bench/host_frames/")
    if unknown := set(args.loads) - set(LOADS):
        ap.error(f"no load is named {', '.join(sorted(unknown))}")
    loads = args.loads or list(PLAIN if args.release_tree else LOADS)
    tree, label, key = (args.release_tree.resolve(), "release", "release") if args.release_tree else (ROOT, "now", "now")
    with ThreadPoolExecutor(args.j) as pool:
        counted = dict(zip(loads, pool.map(lambda load: measure(load, tree, label), loads)))
    figures: dict[str, dict[str, int]] = json.loads(FIGURES.read_text(encoding="utf-8")) if FIGURES.exists() else {"now": {}, "release": {}}
    print("| load | instructions a frame | figure | change | against the release | against no threads |" + (" frame, us |" if args.time else ""))
    print("|---|---|---|---|---|---|" + ("---|" if args.time else ""))
    slower, faster = [], []
    for load, (exe, n) in counted.items():
        old, release = figures[key].get(load), figures["release"].get(load)
        change = n / old - 1 if old else 0.0
        (slower if change > TOLERANCE else faster if change < -TOLERANCE else []).append(load)
        print(f"| {load} | {n:,} | {f'{old:,}' if old else '-'} | {change:+.1%} | {f'{n / release:.2f}x' if release else '-'} | "
              + (f"{n / plain:.2f}x |" if "+" in load and (plain := counted.get(load.partition("+")[0], (exe, figures[key].get(load.partition("+")[0], 0)))[1]) else "- |")
              + (f" {frame_time(exe)} |" if args.time else ""))
    if args.update or args.release_tree:
        figures[key].update({load: n for load, (_, n) in counted.items()})
        FIGURES.write_text(json.dumps(figures, indent=2) + "\n", encoding="utf-8")
        print(f"stored in {FIGURES.relative_to(ROOT)}")
        return 0
    if faster:
        print(f"faster by more than {TOLERANCE:.0%}: {', '.join(faster)} (--update keeps it)")
    if slower:
        print(f"slower by more than {TOLERANCE:.0%}: {', '.join(slower)} (--update accepts it, with the reason in the commit)")
    return 1 if slower else 0


if __name__ == "__main__":
    sys.exit(main())
