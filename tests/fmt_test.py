# SPDX-License-Identifier: MIT
"""snakehead fmt (specification 7.6, COMPILER.md "The formatter"): `snakehead fmt --no-infer` must write
what `ruff format` writes (line length 88, ruff's defaults) for every test case, every corpus
program and the formatter's own inputs (tests/fmt), and formatting its output again must change
nothing. The differences v1 accepts are listed in KNOWN_GAPS, each with its reason.

    python tests/fmt_test.py [--snakehead PATH] [--ruff PATH] [-v] [FILE ...]
"""
from __future__ import annotations

import argparse
import difflib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# file (relative to the Snakehead directory) -> why its output may differ from ruff's
KNOWN_GAPS: dict[str, str] = {
    # ruff ends a split type parameter list with a comma; the subset's grammar has no trailing
    # comma there, so snakehead fmt writes none (its output must parse again)
    "tests/fmt/generics.py": "no trailing comma after split PEP 695 type parameters",
    # ruff splits a `return a, b` at the first item's brackets too, and at a last subscript, parenthesised item
    # or method chain; snakehead fmt parenthesises the tuple there
    # an `or` of two comparisons whose last operand is (...): ruff splits those, snakehead fmt the call before them
    "tests/cases/std_base64_ascii85.py": "a comparison with a call and a last (...) is split at the call",
    # (a + .. + b) % c + d too long for a line: ruff splits it at the (...) it begins with, snakehead fmt puts all of it in another
    "tests/cases/large_frame_results.py": "a long sum that begins with (...) is split at every operator",
    "tests/fmt/return_splits.py": "a return of two items split at the first item's brackets, or a last subscript, (...) or method chain",
}


def inputs() -> list[Path]:
    files = sorted((ROOT / "tests" / "cases").glob("*.py"))
    files += sorted((ROOT / "tests" / "corpus").glob("*.py"))
    files += sorted((ROOT / "tests" / "fmt").glob("*.py"))
    return files


def ruff_format(ruff: str, text: str) -> str:
    r = subprocess.run([ruff, "format", "--isolated", "--stdin-filename", "input.py", "-"],
                       input=text.encode(), capture_output=True)
    if r.returncode != 0:
        raise RuntimeError(r.stderr.decode())
    return r.stdout.decode()


def snakehead_format(snakehead: Path, tmp: Path, text: str) -> tuple[str, str]:
    f = tmp / "input.py"
    f.write_bytes(text.encode())
    r = subprocess.run([str(snakehead), "fmt", "--no-infer", str(f)], capture_output=True, text=True)
    return f.read_bytes().decode(), r.stderr.strip()


def cli_checks(snakehead: Path, tmp: Path) -> list[str]:
    """--check and --diff write nothing and exit 1 when a file would change; a file that does
    not parse is reported and left as it is."""
    problems = []
    messy, tidy, broken = tmp / "messy.py", tmp / "tidy.py", tmp / "broken.py"
    messy.write_bytes(b"x=1\n")
    tidy.write_bytes(b"x = 1\n")
    broken.write_bytes(b"x = (\n")
    r = subprocess.run([str(snakehead), "fmt", "--check", str(messy), str(tidy)], capture_output=True, text=True)
    if r.returncode != 1 or str(messy) not in r.stdout or str(tidy) in r.stdout or messy.read_text() != "x=1\n":
        problems.append(f"--check: exit {r.returncode}, output {r.stdout!r}")
    r = subprocess.run([str(snakehead), "fmt", "--diff", str(messy)], capture_output=True, text=True)
    if r.returncode != 1 or "-x=1\n+x = 1\n" not in r.stdout or messy.read_text() != "x=1\n":
        problems.append(f"--diff: exit {r.returncode}, output {r.stdout!r}")
    r = subprocess.run([str(snakehead), "fmt", "--check", str(tidy)], capture_output=True, text=True)
    if r.returncode != 0:
        problems.append(f"--check of a formatted file: exit {r.returncode}")
    r = subprocess.run([str(snakehead), "fmt", "--no-infer", str(broken), str(messy)], capture_output=True, text=True)
    if r.returncode == 0 or "error:" not in r.stderr or broken.read_text() != "x = (\n" or messy.read_text() != "x = 1\n":
        problems.append(f"a file that does not parse: exit {r.returncode}, {r.stderr!r}")
    # lines ending in a bare CR: the lexer counts it as a newline, so the formatter must too
    cr = tmp / "cr.py"
    cr.write_bytes(b"print(1)\rprint(2)\r")
    r = subprocess.run([str(snakehead), "fmt", "--no-infer", str(cr)], capture_output=True, text=True)
    if r.returncode != 0 or cr.read_bytes() != b"print(1)\nprint(2)\n":
        problems.append(f"a file with CR line endings: exit {r.returncode}, {cr.read_bytes()!r}")
    return problems


def show_diff(expected: str, got: str, name: str, limit: int) -> None:
    lines = list(difflib.unified_diff(expected.splitlines(keepends=True), got.splitlines(keepends=True),
                                      f"ruff format {name}", f"snakehead fmt {name}"))
    sys.stdout.writelines(lines[:limit])
    if len(lines) > limit:
        print(f"  ... {len(lines) - limit} more lines")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--ruff", default=shutil.which("ruff") or "ruff")
    ap.add_argument("-v", "--verbose", action="store_true", help="show the whole diff of each failure")
    ap.add_argument("files", nargs="*", type=Path)
    args = ap.parse_args()
    files = [f.resolve() for f in args.files] or inputs()
    failed = 0
    gaps = 0
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        for problem in cli_checks(args.snakehead, tmp):
            print(f"FAIL snakehead fmt {problem}")
            failed += 1
        for path in files:
            name = path.relative_to(ROOT).as_posix() if path.is_relative_to(ROOT) else str(path)
            text = path.read_bytes().decode()
            expected = ruff_format(args.ruff, text)
            got, err = snakehead_format(args.snakehead, tmp, text)
            if err:
                print(f"FAIL {name}: {err}")
                failed += 1
                continue
            again, err = snakehead_format(args.snakehead, tmp, got)
            if again != got or err:
                print(f"FAIL {name}: not idempotent {err}")
                show_diff(got, again, name, 10_000 if args.verbose else 30)
                failed += 1
                continue
            if got == expected:
                if name in KNOWN_GAPS:
                    print(f"note {name}: listed as a known gap but now equal to ruff's output")
                continue
            if name in KNOWN_GAPS:
                gaps += 1
                continue
            print(f"FAIL {name}: differs from ruff format")
            show_diff(expected, got, name, 10_000 if args.verbose else 40)
            failed += 1
    print(f"{len(files) - failed - gaps} of {len(files)} files formatted as ruff formats them"
          f" ({gaps} known gaps, {failed} failures)")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
