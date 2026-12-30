# SPDX-License-Identifier: MIT
"""The parsers that polypact makes of python.polypact (docs/design/parser-generator.md): the OCaml compiler's and the
port's. They are checked in, so building Snakehead needs neither polypact nor Rust.

    python compiler/polypact/generate.py --polypact PATH     # write them, with the program of COMMIT
    python compiler/polypact/generate.py --check             # each is what was written from the spec as it is

--check reads the digests that generated.txt holds: of the spec, and of each file made of it. With --polypact too, it runs
the program and compares what it writes."""
from __future__ import annotations

import argparse
import hashlib
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
HERE = Path(__file__).resolve().parent
COMMIT = "4ed954715d63ebb3d66d17743b1a10b94095b4a4"  # of https://github.com/aita/polypact
SPEC = HERE / "python.polypact"
TYPES = HERE / "ast.types"  # the types of ast.ml that the OCaml one uses
RECORD = HERE / "generated.txt"
# the file, the line before what polypact writes, and how it is made
MADE = [
    (ROOT / "compiler" / "ocaml" / "src" / "syntax" / "pygram.ml", "(* SPDX-License-Identifier: MIT *)\n", ["--target", "ocaml", "--types", str(TYPES)]),
    (ROOT / "compiler" / "python" / "syntax" / "pygram.py", "# SPDX-License-Identifier: MIT\n", ["--target", "python", "--opt", "style=plain"]),
]


def digest(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


def written(polypact: str, first: str, how: list[str], name: str) -> bytes:
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run([polypact, "build", str(SPEC), *how, "-o", tmp], check=True, capture_output=True)
        return first.encode() + (Path(tmp) / name).read_bytes()


def record() -> str:
    lines = [f"polypact {COMMIT}"] + [f"{digest(p)}  {p.relative_to(ROOT).as_posix()}" for p in [SPEC, TYPES, *(p for p, _, _ in MADE)]]
    return "".join(line + "\n" for line in lines)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--polypact")
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args()
    if not (args.polypact or args.check):
        ap.error("--polypact PATH, or --check")
    ok = True
    if args.polypact:
        for path, first, how in MADE:
            text = written(args.polypact, first, how, path.name)
            if not args.check:
                path.write_bytes(text)
            elif text != path.read_bytes():
                ok = False
                print(f"FAIL {path.relative_to(ROOT)} is not what this polypact writes (it is of {COMMIT})")
    if not args.check:
        RECORD.write_text(record(), encoding="utf-8", newline="")
    elif RECORD.read_text(encoding="utf-8") != record():
        ok = False
        print("FAIL the spec or a parser made of it changed by itself: run compiler/polypact/generate.py --polypact PATH "
              f"(polypact {COMMIT})")
    print("generated parsers: " + ("as their spec" if ok else "FAILED"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
