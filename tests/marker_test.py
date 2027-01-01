# SPDX-License-Identifier: MIT
"""The line `# snakehead: mode=python` is a permission where hints are read in dynamic code, as in a program that has typed code too (SPEC.md 3.2): a
program that compiles without it is the same program with it. SNAKEHEAD_PLAIN_HINTS=0 has them read in one of dynamic code alone, which
otherwise reads none and is another program.

    python tests/marker_test.py [NAME ...]

For each program of tests/cases and tests/infer without the line that compiles, `snakehead emit hir` and
`snakehead emit hir --mode=python` print the same document, so both back ends are given the same program. The
others are listed: in CONVERTS an int reaches a float whose type no hint gives, which an ordinary
module converts and dynamic code, as CPython, does not; in WHEN_RUN a value's type is known only when it
runs (`2 ** k` of an int without a hint, a SystemExit's code, a struct format that is no constant, whether
an attribute that a method other than __init__ sets first is there yet, what a function
whose result is a TypeIs[T] says without being the test itself), which an ordinary module takes for one; the other sets say
their reasons.
"""

import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from os import cpu_count
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
MARKER = "# snakehead: mode=python"
CONVERTS = {"generic_constrained_bool_int.py", "generic_constrained_default.py", "hunt_accepts.py", "union_equal_nested.py"}
WHEN_RUN = {"exception_own_attributes.py", "hash_of_large.py", "int_big.py", "int_large_products.py", "late_attributes.py", "isinstance_members_below.py", "released_int_slots.py", "sequences.py", "std_struct_formats.py", "std_sys.py", "system_exit.py",
            "type_is.py"}

# (`**` of floats: a complex of a negative one, as CPython has it, in a module with the line, whose two functions for it are imported)
COMPLEX = {"builtins_more.py", "features_operators.py", "float_pow_last_digit.py", "int_big_containers.py", "int_constants.py", "raising_operand_order.py",
           "raising_operations.py", "recursion_leaf.py", "std_math.py", "storage_given_back.py", "value_operators.py", "values_not_read.py"}
# (a standard module of dynamic code's own, which takes what CPython's takes)
OWN_MODULES = {"std_colorsys.py", "std_random.py"}
# (written in another way that does the same: a class again for each kind of contents (docs/design/flow-types.md, section 20), a default that is
# a constant's name as its value, `except*` by a list of classes)
REWRITTEN = {"exception_groups.py", "fields_and_defaults.py", "protocol_property.py"}
# (the name of a type alias is a value too, as in CPython; cast() says nothing of a value)
TYPES_AS_VALUES = {"features_match_aliases.py", "features_structural.py", "type_statement.py", "typing_cast.py"}
# (a number that the library gives typed code as a float, and a module in python mode as it was given)
AS_GIVEN = {"std_subprocess.py", "std_subprocess_timeout.py"}
OTHERWISE = CONVERTS | WHEN_RUN | COMPLEX | OWN_MODULES | REWRITTEN | TYPES_AS_VALUES | AS_GIVEN
# (a fixed width as a hint changes what is computed, so python mode refuses it: tests/rejects/python_mode_fixed_width.py)
REFUSED = "is a hint that changes what is computed"
# (the hint of a variable of a function's type does not reach what the lambda gives there, so that a list of its results is no list[int]; where python mode
# reads no hints, which is the rule, the program is as CPython's)
NOT_YET = {"closure_values.py"}
# (the numbers of variables, statements and calls start where the runs of the inference before left them; a module's mode is the marker itself)
NUMBERS = re.compile(rb'"(?:id|site)":\d+|"mode":"(?:python|snakehead)"')


def hir(path: Path, *options: str) -> subprocess.CompletedProcess[bytes]:
    return subprocess.run([SNAKEHEAD, "emit", "hir", *options, path], capture_output=True, cwd=ROOT, env={**os.environ, "SNAKEHEAD_PLAIN_HINTS": "0"})


def check(path: Path) -> tuple[str, str]:
    """'left out', 'ok' or 'FAIL', and why."""
    if any(line.strip() == MARKER for line in path.read_text(encoding="utf-8").splitlines()[:10]):
        return "left out", ""
    plain = hir(path)
    if plain.returncode:
        return "left out", ""
    marked = hir(path, "--mode=python")
    if marked.returncode and (REFUSED in marked.stderr.decode(errors="replace") or path.name in NOT_YET):
        return "left out", ""
    if marked.returncode:
        return "FAIL", "refused with the marker: " + marked.stderr.decode(errors="replace").strip()
    same = plain.stdout == marked.stdout or NUMBERS.sub(b"", plain.stdout) == NUMBERS.sub(b"", marked.stdout)
    if same == (path.name in OTHERWISE):
        return "FAIL", "another program with the marker" if not same else "the same program now: take it out of OTHERWISE"
    return "ok", ""


def main() -> int:
    names = sys.argv[1:]
    paths = sorted([*(HERE / "cases").glob("*.py"), *(HERE / "infer").glob("*.py")])
    paths = [p for p in paths if not names or p.name in names or p.stem in names]
    with ThreadPoolExecutor(cpu_count()) as pool:
        results = list(pool.map(check, paths))
    for path, (state, why) in zip(paths, results, strict=True):
        if state == "FAIL":
            print(f"FAIL {path.relative_to(ROOT)}: {why}")
    ok = sum(state == "ok" for state, _ in results)
    failed = sum(state == "FAIL" for state, _ in results)
    print(f"{ok} of {ok + failed} programs the same with the marker as without")
    return 1 if failed or not ok else 0


if __name__ == "__main__":
    sys.exit(main())
