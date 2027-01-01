# SPDX-License-Identifier: MIT
"""Compile-time warnings: each tests/warnings/NAME.py checked prints, on stderr, exactly what
tests/warnings/NAME.expected holds (Syntax.Diag's warnings of code that differs, or may differ,
from CPython, and the checker's other warnings), and so does tests/warnings/DIR/NAME.py, a case
with its own snakehead.toml (a host API) or its own modules (a package beside it); then the
options that switch them off or make them errors.

    python tests/warnings_test.py [--snakehead PATH] [--update]
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CASES = ROOT / "tests" / "warnings"


NO_BIGINT_MARK = "warnings_test: no-bigint"
WASM_MARK = "warnings_test: cc wasm"


def check(snakehead: Path, *argv: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run([str(snakehead), "check", "-X", "no-ast-compare", *argv], capture_output=True, text=True,
                          cwd=ROOT, stdin=subprocess.DEVNULL)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--update", action="store_true", help="rewrite the .expected files")
    args = ap.parse_args()
    failed = 0
    total = 0
    for case in sorted(CASES.glob("*.py")) + sorted(CASES.glob("*/*.py")):
        total += 1
        rel = case.relative_to(ROOT).as_posix()
        # a case about 64-bit int arithmetic (SPEC.md 3.3 with --int=native) says so
        text = case.read_text(encoding="utf-8")
        extra = ['--config=build.int="native"'] if NO_BIGINT_MARK in text else []
        # a case about a module that WebAssembly does not have
        if WASM_MARK in text:
            extra += ["--target=wasm"]
        r = check(args.snakehead, rel, *extra)
        expected_file = case.with_suffix(".expected")
        if args.update:
            expected_file.write_text(r.stderr, encoding="utf-8", newline="\n")
            continue
        expected = expected_file.read_text(encoding="utf-8") if expected_file.exists() else ""
        if r.returncode != 0 or r.stderr.replace("\r\n", "\n") != expected:
            print(f"FAIL {rel} (exit {r.returncode}): expected\n{expected}got\n{r.stderr}")
            failed += 1
    # the options
    diff = "tests/warnings/int_float.py"
    may = "tests/warnings/may_diff.py"
    raises = "tests/warnings/init_import/init_import.py"
    options = [
        (diff, ['--config=lints.cpython-diff="off"'], 0, lambda err: ": warning:" not in err),
        (diff, ['--config=lints.cpython-diff="off"'], 0, lambda err: ": warning:" not in err),
        (diff, ['--config=lints.cpython-may-diff="off"'], 0, lambda err: "[cpython-diff]" in err),
        (diff, ['--config=lints.cpython-diff="error"'], 1,
         lambda err: ": warning:" not in err and "error: differs from CPython: an int where a float" in err),
        (diff, ['--config=lints.cpython-diff="maybe"'], 2, lambda err: 'takes "error", "warn" or "off", not "maybe"' in err),
        (may, ['--config=lints.cpython-may-diff="off"'], 0, lambda err: ": warning:" not in err),
        (may, ['--config=lints.cpython-diff="off"'], 0, lambda err: "[cpython-may-diff]" in err),
        (may, ['--config=lints.cpython-may-diff="error"'], 1,
         lambda err: ": warning:" not in err and "error: may differ from CPython: fact is on a cycle" in err),
        # code that always raises (D1): its own tag
        (raises, ['--config=lints.always-raises="off"'], 0, lambda err: ": warning:" not in err),
        (raises, ['--config=lints.cpython-diff="off"', '--config=lints.cpython-may-diff="off"'], 0, lambda err: "[always-raises]" in err),
        (raises, ['--config=lints.always-raises="error"'], 1,
         lambda err: ": warning:" not in err and "error: always raises: `from ioimp.a import LIMIT`" in err),
        # an import cycle's modules run each other's initialisation once: no recursion
        ("tests/cycles/plain/plain.py", [], 0, lambda err: "cycle of calls" not in err),
        ("tests/cycles/selfimp/selfimp.py", [], 0, lambda err: "cycle of calls" not in err),
    ]
    for case, argv, code, ok in options:
        total += 1
        r = check(args.snakehead, case, *argv)
        if r.returncode != code or not ok(r.stderr):
            print(f"FAIL {case} {' '.join(argv)} (exit {r.returncode}, expected {code}):\n{r.stderr}")
            failed += 1
    if args.update:
        print(f"updated {CASES}")
        return 0
    print(f"{total - failed} of {total} warning checks as expected")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
