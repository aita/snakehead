# SPDX-License-Identifier: MIT
"""--pedantic and the options of the warnings' tags (COMPILER.md, "Warnings"): each tests/pedantic/NAME.py, and
tests/pedantic/DIR/NAME.py with its own snakehead.build, is checked without an option, with --pedantic, and with
--pedantic and the options of each of its lines `# pedantic_test: OPTIONS`. NAME.expected holds what each run prints
on stderr and its exit status. Then the generated C++ and the hints that inference finds must be the same whatever the
options say, as long as nothing is an error, and wrong options and project files must be refused.

    python tests/pedantic_test.py [--snakehead PATH] [--update]
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CASES = ROOT / "tests" / "pedantic"

TAGS = ["cpython-diff", "cpython-may-diff", "always-raises", "unused-ignore", "untyped", "never-called"]

# A project file, options, and what the error says
WRONG = [
    ('warnings(always_raise="error")', [], "there is no warning tag always_raise: warnings(...) takes cpython_diff, "),
    ('warnings(always_raises="on")', [], 'always_raises= takes "error", "warn" or "off"'),
    ("warnings(always_raises=True)", [], "always_raises must be a string"),
    ('warnings("error")', [], "warnings(...) takes keyword arguments"),
    ('warnings(always_raises="off")\nwarnings(cpython_diff="off")', [], "warnings(...) may appear only once"),
    ('build(pedantic="yes")', [], "pedantic must be True or False"),
    ("", ["--unused-ignore-warnings=yes"], "expected error, warn or off"),
    ("", ["--pedantic-warnings=error"], "unknown option --pedantic-warnings=error"),
]


def run(snakehead: Path, cmd: str, *argv: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run([str(snakehead), cmd, *argv], capture_output=True, text=True, encoding="utf-8", cwd=ROOT,
                          stdin=subprocess.DEVNULL)


def outputs(snakehead: Path, case: Path) -> str:
    rel = case.relative_to(ROOT).as_posix()
    own = re.findall(r"^# pedantic_test: (.*)$", case.read_text(encoding="utf-8"), re.M)
    out = []
    for options in [[], ["--pedantic"], *(["--pedantic", *line.split()] for line in own)]:
        r = run(snakehead, "check", "--no-ast-compare", rel, *options)
        out.append(f"$ {' '.join(options) or '(no option)'}\n{r.stderr}exit {r.returncode}\n")
    return "\n".join(out)


def generated(snakehead: Path, case: Path, options: list[str]) -> dict[str, bytes] | str:
    """The C++ of a program with its source map, and the types inference found; or the error."""
    with tempfile.TemporaryDirectory() as tmp:
        r = run(snakehead, "cpp", str(case), "-o", tmp, *options)
        shown = run(snakehead, "check", "--no-ast-compare", "--show-inferred", str(case), *options)
        if r.returncode != 0 or shown.returncode != 0:
            return r.stderr + shown.stderr
        files = {p.relative_to(tmp).as_posix(): p.read_bytes() for p in sorted(Path(tmp).rglob("*")) if p.is_file()}
        return {**files, "(inferred)": shown.stdout.encode()}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--update", action="store_true", help="rewrite the .expected files")
    args = ap.parse_args()
    failed = 0
    cases = sorted(CASES.glob("*.py")) + sorted(CASES.glob("*/*.py"))
    cases = [c for c in cases if c.parent == CASES or c.stem == c.parent.name]
    with ThreadPoolExecutor(4) as pool:
        for case, got in zip(cases, pool.map(lambda c: outputs(args.snakehead, c), cases)):
            expected = case.with_suffix(".expected")
            if args.update:
                expected.write_text(got, encoding="utf-8", newline="\n")
            elif not expected.exists() or expected.read_text(encoding="utf-8") != got:
                print(f"FAIL {case.relative_to(ROOT)}: got\n{got}")
                failed += 1
        # the options change nothing but what is said
        off = [f"--{t}-warnings=off" for t in TAGS]
        warn = ["--pedantic", *(f"--{t}-warnings=warn" for t in TAGS)]
        for case, a, b in zip(cases, pool.map(lambda c: generated(args.snakehead, c, off), cases),
                              pool.map(lambda c: generated(args.snakehead, c, warn), cases)):
            if (isinstance(a, str) or a != b) and case.stem != "never_called_error":   # (an error with any option)
                print(f"FAIL {case.relative_to(ROOT)}: the C++ or the inferred types differ with the options"
                      + (f"\n{a}" if isinstance(a, str) else ""))
                failed += 1
    with tempfile.TemporaryDirectory() as tmp:
        program = Path(tmp) / "program.py"
        program.write_text("print(1)\n", encoding="utf-8")
        for text, options, error in WRONG:
            (Path(tmp) / "snakehead.build").write_text(text + "\n", encoding="utf-8")
            r = run(args.snakehead, "check", "--no-ast-compare", str(program), *options)
            if r.returncode == 0 or error not in r.stderr:
                print(f"FAIL {text!r} {options}: expected an error with {error!r}, got (exit {r.returncode})\n{r.stderr}")
                failed += 1
    if args.update:
        print(f"updated {CASES}")
    total = 2 * len(cases) + len(WRONG)
    print(f"{total - failed} of {total} checks of --pedantic as expected")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
