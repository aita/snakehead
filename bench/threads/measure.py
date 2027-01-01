# SPDX-License-Identifier: MIT
"""The threads of a machine, in one command: how they scale, and how long the collector stops them.

    python bench/threads/measure.py [--threads N] [--cc CC]

Builds scale.py and pauses.py (release, both values of threads in [build]) into build/threads-measure and runs them with N threads (default:
the machine's processors, and half of them). The pauses are reported by a clang build alone. docs/memory.md, "The pauses of threads", says what the lines mean.
"""

import argparse
import os
import platform
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "bench"))
import originals  # noqa: E402
EXE = ".exe" if os.name == "nt" else ""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--threads", type=int, action="append", help="how many threads (may be given again)")
    ap.add_argument("--cc", default=None, help="the C++ compiler (default: the one snakehead finds)")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    args = ap.parse_args()
    originals.check("bench/threads/")
    cores = os.cpu_count() or 1
    counts = args.threads or sorted({max(1, cores // 2), cores})
    print(f"{platform.system()} {platform.machine()}, {cores} processors", flush=True)
    env = {**os.environ, "SNAKEHEAD_CLANG_FLAGS": f"{os.environ.get('SNAKEHEAD_CLANG_FLAGS', '')} -DSNAKEHEAD_PAUSE_REPORT".strip()}
    for mode in ("atomic", "racy"):
        for program, extra in (("scale", os.environ), ("pauses", env)):
            out = ROOT / "build" / "threads-measure" / f"{program}-{mode}"
            cmd = [str(args.snakehead), "build", "--release", f'--config=build.threads="{mode}"', str(ROOT / "bench" / "threads" / f"{program}.py"), "--build-dir", str(out)]
            r = subprocess.run(cmd + (["--cc", args.cc] if args.cc else []), env=dict(extra), capture_output=True, text=True)
            exes = sorted(out.glob(f"*/{program}.exe"), key=lambda p: p.stat().st_mtime)
            if r.returncode != 0 or not exes:
                print(r.stdout + r.stderr, file=sys.stderr)
                return 1
            for n in counts:
                print(f"\n== {program}, threads = {mode}, {n} threads", flush=True)
                arguments = [str(n)] if program == "scale" else [str(n), "1000000", "2000000", "locked"]
                code = subprocess.run([str(exes[-1]), *arguments]).returncode
                if code != 0:
                    return code
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
