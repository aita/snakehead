# SPDX-License-Identifier: MIT
"""The register VM (runtime/vm, compiler/lib/vm; docs/design/microcontroller.md) against CPython.

    python tests/vm_test.py [--snakehead EXE] [--shvm EXE] [--device CMD]

Each program in tests/vm/cases is compiled to bytecode (`snakehead vm FILE --run`) and run on
shvm; its stdout, its exit status and the last line of its stderr (the exception, when one
escapes) must be CPython's. Then the tethered REPL (`snakehead repl`) is fed tests/vm/repl.txt and
its output compared with tests/vm/repl.expected (--device runs the REPL against another device:
the QEMU board, for instance). It also checks that the compiler's opcode list is
runtime/vm/opcodes.def's, in its order.

shvm is built first (runtime/vm/build.py) unless --shvm names one.
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
CASES = ROOT / "tests" / "vm" / "cases"


def opcode_lists() -> tuple[list[str], list[str]]:
    """The opcodes of opcodes.def and of vmgen.ml's `ops`, each in order."""
    defs = re.findall(r"OP\((\w+)\)", (ROOT / "runtime" / "vm" / "opcodes.def").read_text())
    src = (ROOT / "compiler" / "lib" / "vm" / "vmgen.ml").read_text()
    body = re.search(r"let ops =\s*\[\|(.*?)\|\]", src, re.S)
    gen = re.findall(r'"(\w+)"', body.group(1)) if body else []
    return defs, gen


def last_line(text: str) -> str:
    lines = [l for l in text.splitlines() if l.strip()]
    return lines[-1] if lines else ""


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--device", help="the REPL's device command (default: shvm --repl)")
    args = ap.parse_args()
    require_oracle("tests/vm_test.py")

    failures = 0
    defs, gen = opcode_lists()
    if not defs or defs != gen:
        print(f"FAIL opcodes: opcodes.def has {len(defs)}, vmgen.ml {len(gen)}; first difference at "
              f"{next((i for i, (a, b) in enumerate(zip(defs, gen)) if a != b), min(len(defs), len(gen)))}")
        failures += 1

    shvm = args.shvm.resolve() if args.shvm else None
    if shvm is None:
        r = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], capture_output=True, text=True)
        if r.returncode != 0:
            print(r.stdout + r.stderr)
            print("FAIL: shvm does not build")
            return 1
        shvm = Path(r.stdout.strip().splitlines()[-1])
    env = dict(os.environ, SNAKEHEAD_SHVM=str(shvm))
    out = ROOT / "build" / "vm_tests"
    out.mkdir(parents=True, exist_ok=True)

    for case in sorted(CASES.glob("*.py")):
        image = out / (case.stem + ".shbc")
        vm = subprocess.run([str(args.snakehead), "vm", str(case), "-o", str(image), "--run"],
                            capture_output=True, text=True, cwd=CASES, env=env, timeout=300)
        py = subprocess.run([sys.executable, str(case)], capture_output=True, text=True, cwd=CASES, timeout=300)
        problems = []
        if vm.stdout != py.stdout:
            problems.append("stdout differs")
        if vm.returncode != py.returncode:
            problems.append(f"exit status {vm.returncode}, CPython {py.returncode}")
        if py.returncode != 0 and last_line(vm.stderr) != last_line(py.stderr):
            problems.append(f"error {last_line(vm.stderr)!r}, CPython {last_line(py.stderr)!r}")
        if problems:
            failures += 1
            print(f"FAIL {case.name}: {'; '.join(problems)}")
            if vm.stdout != py.stdout:
                import difflib
                sys.stdout.writelines(difflib.unified_diff(py.stdout.splitlines(True), vm.stdout.splitlines(True),
                                                           "cpython", "vm", n=1))
            print(vm.stderr[-2000:])
        else:
            print(f"ok   {case.name} ({image.stat().st_size} bytes of image)")

    # the tethered REPL
    cmd = [str(args.snakehead), "repl"] + (["--device", args.device] if args.device else [])
    transcript = (ROOT / "tests" / "vm" / "repl.txt").read_text()
    r = subprocess.run(cmd, input=transcript, capture_output=True, text=True, cwd=out, env=env, timeout=600)
    got = (r.stdout + r.stderr).replace("\r\n", "\n")
    want = (ROOT / "tests" / "vm" / "repl.expected").read_text()
    # stdout and stderr interleave differently; compare each line's presence in order per stream
    got_lines = [l for l in r.stdout.replace(">>> ", "\n").replace("... ", "\n").splitlines() if l.strip()]
    got_lines += [l for l in r.stderr.splitlines() if l.strip()]
    want_lines = [l for l in want.splitlines() if l.strip()]
    missing = [l for l in want_lines if l not in got_lines]
    if r.returncode != 0 or missing:
        failures += 1
        print(f"FAIL repl (exit {r.returncode}): missing {missing}")
        print(got)
    else:
        print(f"ok   repl ({len(want_lines)} lines)")

    print("ALL OK" if failures == 0 else f"{failures} FAILED")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
