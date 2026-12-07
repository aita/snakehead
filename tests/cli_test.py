"""Errors that are not of a place in a program (a missing file, an unknown toolchain) print as
every user error does: `WHERE: error: MESSAGE`, WHERE "snakehead" when no file is concerned.

    python tests/cli_test.py [--snakehead PATH]
"""
from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

CASES = [
    (["check", "tests/no_such_program.py"], "snakehead: error: tests/no_such_program.py: No such file or directory"),
    (["build", "corpus/aobench.py", "--cc", "no_such_toolchain"], "snakehead: error: unknown toolchain no_such_toolchain"),
    # the shipping kind is a build under a host: a stand-alone program keeps its interrupt checks
    (["build", "corpus/aobench.py", "--shipping"],
     "snakehead: error: --shipping builds a program under a host (build(main=...) or build(runner=...) "
     "in snakehead.build): a stand-alone program keeps its interrupt checks (SPEC.md 4.6)"),
    (["cpp", "corpus/aobench.py", "--shipping"], "snakehead cpp: --shipping is a kind of build: use it with build or run"),
    # the profiles are options of build and run (--release, --dev), not files
    (["run", "corpus/aobench.py", "--release", "--dev", "--cc", "no_such_toolchain"],
     "snakehead: error: unknown toolchain no_such_toolchain"),
    # a WebAssembly report needs the program's .wasm beside its .js
    (["symbolize", "build/wasm/no_such_program.js"], "snakehead: error: build/wasm/no_such_program.wasm: No such file or directory"),
    # an error of a whole file: a program built with a generated main needs an entry point
    # (snakehead check accepts a module without one; it writes nothing)
    (["cpp", "tests/rejects/modules/lib/helpers.py"],
     "tests/rejects/modules/lib/helpers.py: error: no entry point: add `if __name__ == \"__main__\": main()`, "
     "or build(entry=...) or build(main=...) in snakehead.build"),
    # the header form includes the hosts as headers: a host given as a C++ module needs modules
    (["cpp", "tests/hosts/reentry/reentry.py", "--no-modules"],
     "snakehead: error: the host API host that reentry.py imports is a C++ module: a build without C++ modules "
     "(--no-modules, build(modules=False), or --cc gcc) needs its host API as a header (__cpp_header__)"),
]


def quiet_build(snakehead: Path) -> int:
    """A build that imports time (the C++ module __snk_u_time, a name clang reserves) prints no
    compiler warning (-Wno-reserved-module-identifier)."""
    if not shutil.which("clang++"):
        return 0
    with tempfile.TemporaryDirectory() as tmp:
        r = subprocess.run([str(snakehead), "build", "tests/modules/timeclash/timeclash.py", "--cc", "clang", "-o", tmp],
                           capture_output=True, text=True, cwd=ROOT, stdin=subprocess.DEVNULL)
    if r.returncode != 0 or "warning" in r.stderr:
        print(f"FAIL a build importing time: exit {r.returncode}, stderr: {r.stderr}")
        return 1
    return 0


def ast_compare_paths(snakehead: Path) -> int:
    """`snakehead check` compares each file's tree with CPython's in one process, which reads the
    files' paths one to a line: a path with U+2028, U+0085 or a form feed (which str.splitlines()
    splits at) is compared like any other."""
    failed = 0
    for name in ("a\u2028b.py", "a\u0085b.py", "a\x0cb.py"):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / name
            try:
                src.write_text("def main() -> None:\n    print(1)\n\n\nif __name__ == \"__main__\":\n    main()\n", encoding="utf-8")
            except OSError:
                continue   # (the file system does not take the name)
            r = subprocess.run([str(snakehead), "check", str(src)], capture_output=True, text=True, cwd=ROOT,
                               stdin=subprocess.DEVNULL)
        if r.returncode != 0 or "not compared with CPython" in r.stderr:
            print(f"FAIL snakehead check of {name!r}: exit {r.returncode}, stderr: {r.stderr!r}")
            failed += 1
    return failed


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "bin" / "main.exe")
    args = ap.parse_args()
    failed = 0
    for argv, expected in CASES:
        r = subprocess.run([str(args.snakehead), *argv], capture_output=True, text=True, cwd=ROOT,
                           stdin=subprocess.DEVNULL)
        if r.returncode == 0 or r.stderr.strip() != expected:
            print(f"FAIL snakehead {' '.join(argv)}: expected {expected!r}\n  got: {r.stderr.strip()!r}")
            failed += 1
    print(f"{len(CASES) - failed} of {len(CASES)} command-line errors as expected")
    failed += quiet_build(args.snakehead)
    failed += ast_compare_paths(args.snakehead)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
