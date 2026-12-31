# SPDX-License-Identifier: MIT
"""What a log call costs (docs/design/log.md, section 9): instructions a call, against stored figures.

    python bench/log/cost.py            # the check: fails where a call got dearer
    python bench/log/cost.py --update   # stores what it counts as the figures

calls.py is built in the release profile, and valgrind counts a run of many calls of each kind less a run of
few, less the same for an empty loop. The records go to /dev/null: a write's own instructions are the system's,
which valgrind does not count. `program` and `bind` leave objects behind, and are counted before the first
collection: how much a collection finds, and how many there are, changes from run to run by more than what is
measured here. What the collector costs is so not in their figures (bench/README.md has its own programs).

Needs the compiler (dune build), clang++ and lld 18, valgrind.
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(ROOT / "bench"))
import originals  # noqa: E402
FIGURES = HERE / "figures.json"
KINDS = ("off", "logger_off", "name_off", "json3", "json6", "text3", "program", "bind")
FEW, MANY = 1000, 11000
# (few enough for no collection)
ALLOCATING, FEW_OBJECTS, MANY_OBJECTS = ("program", "bind"), 200, 1000
TOLERANCE = 0.05


def count(exe: Path, kind: str, n: int) -> int:
    with tempfile.NamedTemporaryFile("r", suffix=".cg") as out:
        r = subprocess.run(["valgrind", "--tool=callgrind", f"--callgrind-out-file={out.name}", str(exe), kind, str(n)], capture_output=True)
        m = re.search(rb"Collected : (\d+)", r.stderr)
        if r.returncode != 0 or m is None:
            raise SystemExit(f"{kind}: exit status {r.returncode}\n{r.stderr[-2000:].decode(errors='replace')}")
        return int(m.group(1))


def calls(kind: str) -> tuple[int, int]:
    return (FEW_OBJECTS, MANY_OBJECTS) if kind in ALLOCATING else (FEW, MANY)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--update", action="store_true")
    a = ap.parse_args()
    originals.check("bench/log/")
    out = ROOT / "build" / "bench-log"
    built = subprocess.run([str(a.snakehead), "build", str(HERE / "calls.py"), "--release", "--build-dir", str(out)], capture_output=True, text=True, cwd=ROOT)
    if built.returncode != 0:
        raise SystemExit(built.stderr)
    exe = next(p for p in out.rglob("calls*") if p.name in ("calls", "calls.exe"))
    with ThreadPoolExecutor() as pool:
        jobs = {k: [pool.submit(count, exe, k, n) for n in calls(k)] for k in ("nothing", *KINDS)}
        each = {k: (many.result() - few.result()) / (calls(k)[1] - calls(k)[0]) for k, (few, many) in jobs.items()}
    now = {k: round(each[k] - each["nothing"], 1) for k in KINDS}
    if a.update:
        FIGURES.write_text(json.dumps(now, indent=2) + "\n", encoding="utf-8")
    want: dict[str, float] = json.loads(FIGURES.read_text(encoding="utf-8")) if FIGURES.exists() else {}
    worse = 0
    print("| call | instructions | stored |\n|---|---|---|")
    for k in KINDS:
        # (half an instruction of a call that has two is no change)
        dearer = k not in want or now[k] > want[k] * (1 + TOLERANCE) + 0.5
        worse += dearer
        print(f"| {k} | {now[k]} | {want.get(k, 'none')}{' DEARER' if dearer else ''} |")
    return 1 if worse else 0


if __name__ == "__main__":
    sys.exit(main())
