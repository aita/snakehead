# SPDX-License-Identifier: MIT
"""sys.argv of a built program is CPython's, whatever characters the arguments hold: on Windows
main's argv is in the system's code page, elsewhere it may hold bytes that are no UTF-8.

    python tests/argv_test.py [--cc clang] [--snakehead PATH]
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROGRAM = """import sys

for a in sys.argv[1:]:
    print(len(a), [ord(c) for c in a])
"""
ARGS = [
    "\xe9",
    "e\u0301",
    "\u65e5\u672c",
    "\U0001f600",
    "a*",
    "",
    'a "b" c\\\\',
    "\u20ac\u0416\u05d0",
]
# a lone surrogate, of a file's name for instance; elsewhere bytes that are no UTF-8
ODD = (
    ["a\ud800b"]
    if os.name == "nt"
    else [
        os.fsdecode(b)
        for b in (
            b"a\xffb",
            b"\xc3",
            b"\xed\xa0\x80",
            b"\xf0\x9f\x98",
            b"\xe9t\xc3\xa9",
        )
    ]
)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang")
    ap.add_argument(
        "--snakehead",
        type=Path,
        default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe",
    )
    args = ap.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / "argvs.py"
        src.write_text(PROGRAM, encoding="utf-8")
        b = subprocess.run(
            [
                str(args.snakehead),
                "build",
                str(src),
                "--cc",
                args.cc,
                "--build-dir",
                str(Path(tmp) / "out"),
            ],
            capture_output=True,
            text=True,
            stdin=subprocess.DEVNULL,
        )
        if b.returncode != 0:
            print(f"FAIL the build failed\n{b.stdout}{b.stderr}")
            return 1
        exe = b.stdout.strip().splitlines()[-1]
        # (a UTF-8 locale or the C one: CPython decodes the arguments as UTF-8 in both)
        want = subprocess.run(
            [sys.executable, str(src), *ARGS, *ODD], capture_output=True, text=True
        ).stdout
        r = subprocess.run([exe, *ARGS, *ODD], capture_output=True, text=True)
    if r.returncode != 0 or r.stdout != want:
        print(
            f"FAIL status {r.returncode}{r.stderr}\n--- CPython\n{want}--- {args.cc}\n{r.stdout}"
        )
        return 1
    print(f"{len(ARGS) + len(ODD)} arguments as CPython reads them ({args.cc})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
