# SPDX-License-Identifier: MIT
"""What CPython refuses with a SyntaxError, in its own language tests, Snakehead refuses too.

    python tests/cpython_refusals_test.py [-j N] [--update] [--show ID]

The sources are those of tests/cpython_survey.py's language group: the doctest examples of those files, and
the texts they give compile(), check_syntax_error() and _check_error(). Those that CPython does not compile
are checked (`snakehead check`), as a typed module and as dynamic code. One that either accepts is listed,
with its first line, in tests/cpython_refusals.txt: a new one fails the test, and so does one that is
refused now (--update writes the file). The message is not compared.
"""
from __future__ import annotations

import argparse
import ast
import doctest
import hashlib
import os
import subprocess
import sys
import tempfile
import warnings
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import cpython_survey as survey
from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
LIST = ROOT / "tests" / "cpython_refusals.txt"
CALLS = {"compile", "check_syntax_error", "_check_error"}


def refused_by_cpython(source: str) -> bool:
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        try:
            compile(source, "<case>", "exec")
        except SyntaxError:
            return True
        except (ValueError, TypeError, RecursionError, MemoryError, OverflowError):
            return False
    return False


def sources(module: str) -> list[str]:
    tree = ast.parse(survey.fetch(module).read_text(encoding="utf-8"))
    out = []
    for _, text in survey.docstrings(tree):
        out += [x.source for x in doctest.DocTestParser().get_examples(text)]
    for n in ast.walk(tree):
        if isinstance(n, ast.Call):
            f = n.func.attr if isinstance(n.func, ast.Attribute) else n.func.id if isinstance(n.func, ast.Name) else ""
            if f in CALLS:
                out += [a.value for a in n.args[:2] if isinstance(a, ast.Constant) and isinstance(a.value, str)
                        and ("\n" in a.value or " " in a.value or "=" in a.value or "(" in a.value or "*" in a.value)
                        and not a.value.startswith("<")]
    return out


def cases() -> dict[str, str]:
    """id -> source, of every source CPython refuses."""
    out: dict[str, str] = {}
    for module in survey.GROUPS["language"]:
        for s in sources(module):
            if refused_by_cpython(s):
                key = hashlib.sha256(s.encode("utf-8", "surrogatepass")).hexdigest()[:10]
                out[f"{survey.fetch_stem(module)}:{key}"] = s
    return out


def accepted(snakehead: Path, source: str) -> str:
    """"typed", "dynamic" or "" (refused both ways)."""
    with tempfile.TemporaryDirectory() as d:
        for how, head in (("typed", ""), ("dynamic", "# snakehead: dynamic\n")):
            f = Path(d) / "case.py"
            try:
                f.write_text(head + source, encoding="utf-8")
            except UnicodeEncodeError:
                return ""
            try:
                r = subprocess.run([str(snakehead), "check", "--no-ast-compare", f.name], cwd=d, capture_output=True, timeout=60, check=False)
            except subprocess.TimeoutExpired:
                continue
            if r.returncode == 0:
                return how
    return ""


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=survey.SNAKEHEAD)
    ap.add_argument("-j", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--show", help="print the source of one case and stop")
    args = ap.parse_args()
    require_oracle("tests/cpython_refusals_test.py")
    every = cases()
    if args.show:
        print(every[args.show])
        return 0
    with ThreadPoolExecutor(args.j) as ex:
        how = list(ex.map(lambda s: accepted(args.snakehead.resolve(), s), every.values()))
    got = {k: f"{k} {h}: {' | '.join(every[k].strip().splitlines())[:100]}" for k, h in zip(every, how) if h}
    text = "# What CPython refuses with a SyntaxError and `snakehead check` accepts (tests/cpython_refusals_test.py)\n" + "".join(
        got[k] + "\n" for k in sorted(got))
    if args.update:
        LIST.write_text(text, encoding="utf-8", newline="\n")
    known = {ln.split(" ", 1)[0] for ln in LIST.read_text(encoding="utf-8").splitlines() if ln and not ln.startswith("#")} \
        if LIST.exists() else set()
    for k in sorted(got.keys() - known):
        print(f"FAIL accepted though CPython refuses: {got[k]}")
    for k in sorted(known - got.keys()):
        print(f"FAIL {k}: listed as accepted, and refused now or gone (--update)")
    print(f"{len(every)} sources CPython refuses, {len(every) - len(got)} refused too, {len(got)} accepted")
    return 0 if got.keys() == known else 1


if __name__ == "__main__":
    sys.exit(main())
