# SPDX-License-Identifier: MIT
"""Differential parser test (specification 7.1): Snakehead's tree against CPython's.

    python tests/parser/diff_test.py [--snakehead PATH] [FILE_OR_DIR ...]
    python tests/parser/diff_test.py --stdlib [--snakehead PATH]

For every file (default: tests/corpus/*.py and tests/parser/cases/*.py) the normalised
dump of `snakehead emit ast` must equal tests/parser/ast_dump.py's dump of
CPython's `ast`. With `--allow-reject`, a file Snakehead rejects with a syntax error
counts as passing (for running over files outside the subset, such as CPython's
own Lib); a file it accepts must still give an equal tree. `--stdlib` runs over the standard
library of the CPython running the test (its Lib, without site-packages: thousands of real files,
its test suite included), with `--allow-reject` implied.

Then `ast_dump.py --batch` (what `snakehead check` runs, once for all the files of a program) must
give each file the line its single dump gives, and an empty line to a file CPython cannot parse;
and `snakehead check` of a program of several modules compares them all (no note, "ok").
"""
from __future__ import annotations

import argparse
import subprocess
import sysconfig
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE))

import ast_dump  # noqa: E402


def default_snakehead() -> Path:
    return ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"


def files(args: list[str]) -> list[Path]:
    if not args:
        return sorted((ROOT / "tests" / "corpus").glob("*.py")) + sorted((HERE / "cases").glob("*.py"))
    out: list[Path] = []
    for a in args:
        p = Path(a)
        out += sorted(p.rglob("*.py")) if p.is_dir() else [p]
    return out


def stdlib_files() -> list[Path]:
    """The .py files of this CPython's standard library, without third-party packages."""
    lib = Path(sysconfig.get_paths()["stdlib"])
    return [p for p in sorted(lib.rglob("*.py")) if "site-packages" not in p.relative_to(lib).parts]


def first_difference(a: str, b: str) -> str:
    i = next((k for k in range(min(len(a), len(b))) if a[k] != b[k]), min(len(a), len(b)))
    lo = max(0, i - 120)
    return f"  snakehead:   ...{a[lo:i + 80]}\n  CPython: ...{b[lo:i + 80]}"


def batch_differences(paths: list[Path]) -> list[str]:
    """`ast_dump.py --batch` over PATHS and a file CPython cannot parse, against the single dumps."""
    with tempfile.TemporaryDirectory() as tmp:
        bad = Path(tmp) / "not_python.py"
        bad.write_text("def f(:\n", encoding="utf-8")
        listed = [*paths, bad]
        lst = Path(tmp) / "files.txt"
        lst.write_bytes("".join(f"{p}\n" for p in listed).encode("utf-8"))   # no CRLF on Windows
        r = subprocess.run([sys.executable, "-I", str(HERE / "ast_dump.py"), "--batch", str(lst)], capture_output=True)
        lines = r.stdout.decode("ascii").split("\n")
        out = []
        if r.returncode != 0 or len(lines) != len(listed) + 1 or lines[-1] != "":
            return [f"--batch: exit status {r.returncode}, {len(lines) - 1} lines for {len(listed)} files"]
        for p, line in zip(listed, lines):
            try:
                want = ast_dump.dump(str(p))
            except (SyntaxError, ValueError, UnicodeDecodeError, RecursionError):
                want = ""
            if line != want:
                out.append(f"--batch {p}: not its single dump")
        return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=default_snakehead())
    ap.add_argument("--allow-reject", action="store_true")
    ap.add_argument("--stdlib", action="store_true")
    ap.add_argument("-q", "--quiet", action="store_true")
    ap.add_argument("paths", nargs="*")
    args = ap.parse_args()
    if args.stdlib:
        args.allow_reject = True
    targets = stdlib_files() if args.stdlib else files(args.paths)
    passed = rejected = failed = skipped = 0
    for f in targets:
        try:
            source = f.read_bytes()
            expected = ast_dump.node(ast_dump.ast.parse(source, filename=str(f)))
        except (SyntaxError, ValueError, UnicodeDecodeError, RecursionError):
            skipped += 1   # not valid Python for this CPython
            continue
        r = subprocess.run([str(args.snakehead), "emit", "ast", str(f)], capture_output=True)
        if r.returncode != 0:
            if args.allow_reject:
                rejected += 1
                if not args.quiet:
                    print(f"rejected {f}: {r.stderr.decode(errors='replace').strip()}")
                continue
            failed += 1
            print(f"FAIL {f}: {r.stderr.decode(errors='replace').strip()}")
            continue
        got = r.stdout.decode("ascii", errors="replace").strip()
        if got == expected:
            passed += 1
        else:
            failed += 1
            print(f"FAIL {f}: trees differ\n{first_difference(got, expected)}")
    print(f"{passed} equal, {rejected} rejected, {failed} different, {skipped} not valid Python")
    problems = batch_differences(targets)
    # a program of several modules: every module compared, by one CPython
    program = ROOT / "tests" / "modules" / "zoo" / "zoo.py"
    if not args.paths and not args.stdlib and program.exists():
        # the trees, not the warnings: a cpython-may-diff warning is warnings_test's business
        r = subprocess.run([str(args.snakehead), "check", str(program),
                            '--config=lints.cpython-diff="off"', '--config=lints.cpython-may-diff="off"',
                            '--config=lints.always-raises="off"'], capture_output=True, text=True)
        if r.returncode != 0 or r.stdout.strip() != f"{program}: ok" or r.stderr.strip():
            problems.append(f"snakehead check {program}: exit status {r.returncode}\n{r.stdout}{r.stderr}")
    for p in problems:
        print(f"FAIL {p}")
    print(f"ast_dump.py --batch and snakehead check: {'as the single dumps' if not problems else f'{len(problems)} problem(s)'}")
    return 1 if failed or problems else 0


if __name__ == "__main__":
    sys.exit(main())
