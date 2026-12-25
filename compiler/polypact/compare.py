# SPDX-License-Identifier: MIT
"""The trial of polypact's parser against menhir's (docs/design/parser-generator.md): no part of the build, and no
test CI runs.

    python compiler/polypact/compare.py [--time] [--stdlib]         # the .py files of the repository, and of this Python's library
    python compiler/polypact/compare.py --polypact PATH              # first: pygram.ml is what this polypact (of COMMIT) writes
"""
from __future__ import annotations

import argparse
import subprocess
import sys
import sysconfig
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
HERE = Path(__file__).resolve().parent
SPDX = b"(* SPDX-License-Identifier: MIT *)\n"  # the line before what polypact writes
COMMIT = "4b6cfebd8917b5b3c509c95f01cc262d257a63ab"  # of https://github.com/aita/polypact


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--polypact", type=Path)
    ap.add_argument("--stdlib", action="store_true")
    ap.add_argument("--time", action="store_true")
    args = ap.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        if args.polypact:
            subprocess.run([str(args.polypact), "build", str(HERE / "python.polypact"), "--target", "ocaml", "-o", str(out)],
                           check=True, capture_output=True)
            if SPDX + (out / "pygram.ml").read_bytes() != (HERE / "pygram.ml").read_bytes():
                print(f"FAIL pygram.ml is not what this polypact writes (it is of {COMMIT})")
                return 1
            print("pygram.ml: as this polypact writes it")
        subprocess.run(["dune", "build", "./compiler/polypact/trial.exe"], cwd=ROOT, check=True)
        listed = subprocess.run(["git", "ls-files", "-z", "*.py"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.split("\0")
        paths = [ROOT / p for p in listed if p and (ROOT / p).is_file()]
        if args.stdlib:
            paths += sorted(p for p in Path(sysconfig.get_path("stdlib")).rglob("*.py") if "site-packages" not in p.parts)
        (out / "list").write_text("".join(f"{p}\n" for p in paths), encoding="utf-8")
        return subprocess.run([str(ROOT / "_build" / "default" / "compiler" / "polypact" / "trial.exe"), str(out / "list"), *(["time"] if args.time else [])]).returncode


if __name__ == "__main__":
    sys.exit(main())
