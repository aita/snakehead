# SPDX-License-Identifier: MIT
"""The range proofs: tests/checks/*.py against their *.txt, the
expected `snakehead check --report=bounds` output (each list index that keeps its bounds check, and why); and
the ordinary classes held by value (`snakehead check --report=values`) of the programs of tests/cases that
tests/checks/values has a *.txt for; and the types found for names without hints, with how many are Anys
(`snakehead check --report=types`), of those that tests/checks/inferred has one for; and the programs
without hints that lose every type for one error (tests/types_lost.py), against tests/checks/types_lost.txt.

    python tests/checks_test.py [--update] [--snakehead PATH]
"""
import argparse
import difflib
import os
import subprocess
import sys
from pathlib import Path

import types_lost

ROOT = Path(__file__).resolve().parent.parent


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--update", action="store_true")
    args = ap.parse_args()
    failed = 0
    checks = ROOT / "tests" / "checks"
    files = [(f, "--report=bounds", f.with_suffix(".txt")) for f in sorted(checks.glob("*.py"))]
    files += [(ROOT / "tests" / "cases" / f"{t.stem}.py", "--report=values", t) for t in sorted((checks / "values").glob("*.txt"))]
    for t in sorted((checks / "inferred").glob("*.txt")):
        case = next((p for d in ("cases", "corpus") if (p := ROOT / "tests" / d / f"{t.stem}.py").exists()), ROOT / "none")
        files.append((case if case.exists() else ROOT / "tests" / "modules" / f"dyn{t.stem}" / f"{t.stem}.py", "--report=types", t))
    for f, report, expected in files:
        r = subprocess.run([str(args.snakehead), "check", "-X", "no-ast-compare", report, f.name], capture_output=True, text=True, cwd=f.parent,
                           env={**os.environ, "SNAKEHEAD_VALUE_CLASSES": "check"})
        got = "".join(line + "\n" for line in r.stdout.splitlines() if not line.endswith(": ok"))
        if args.update:
            expected.write_text(got, encoding="utf-8", newline="\n")
        elif r.returncode != 0 or got != expected.read_text(encoding="utf-8"):
            print(f"FAIL {f.name}\n{r.stderr}{got}")
            failed += 1
    # a mend shortens the list; a program that joins it should do so by its own nature (getattr() of a name computed)
    lost = types_lost.report(types_lost.look_all(args.snakehead.resolve(), types_lost.corpus()))
    held = checks / "types_lost.txt"
    if args.update:
        held.write_text(lost, encoding="utf-8", newline="\n")
    elif lost != held.read_text(encoding="utf-8"):
        print("FAIL types_lost (python tests/types_lost.py says where)")
        print("".join(difflib.unified_diff(held.read_text(encoding="utf-8").splitlines(True), lost.splitlines(True), "expected", "got", n=0)))
        failed += 1
    files.append((held, "", held))
    print(f"{len(files) - failed} of {len(files)} check reports equal")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
