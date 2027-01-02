# SPDX-License-Identifier: MIT
"""--pedantic and the options of the warnings' tags (COMPILER.md, "Warnings"): each tests/pedantic/NAME.py, and
tests/pedantic/DIR/NAME.py with its own snakehead.toml, is checked without an option, with --pedantic, and with
--pedantic and the options of each of its lines `# pedantic_test: OPTIONS`. NAME.expected holds what each run prints
on stderr and its exit status. Then the generated C++ and the hints that inference finds must be the same whatever the
options say, as long as nothing is an error, and wrong options and project files must be refused. The programs of
tests/pedantic/marked.txt must have the reports that their lines are marked with, and no other.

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

TAGS = ["cpython-diff", "cpython-may-diff", "always-raises", "unused-ignore", "untyped", "unchecked-any", "never-called"]

# What is done with an Any (x, the items of xs and of d; s a str, i an int, li a list[int]): refused in typed code, and by
# --unchecked-any-warnings=error in dynamic code
REFUSED = [
    "x.a", "x.a = 1", "x()", "x(1, k=2)", "x.m()", "x.m(s)", "x[0]", "x[1:2]", "x[0] = 1", "x[1:2] = [1]", "del x[0]", "x + 1", "1 + x", "-x", "~x", "x @ x",
    "x += 1", "x == 1", "x != s", "1 < x", "1 in x", "x in xs", "x in li", "for q in x: pass", "if x: pass", "while x: break", "not x", "x and 1", "r = x or 1",
    "r = 1 if x else 2", "assert x", "print(x)", "print(s, x)", "f'{x}'", "f'{x!r}'", "f'{x:>3}'", "'%s' % x", "'{}'.format(x)", "str(x)", "repr(x)", "int(x)",
    "float(x)", "bool(x)", "len(x)", "abs(x)", "list(x)", "tuple(x)", "set(x)", "dict(x)", "sorted(x)", "sum(x)", "min(x)", "max(x, 1)", "iter(x)", "next(x)",
    "enumerate(x)", "zip(x, li)", "reversed(x)", "map(str, x)", "round(x)", "divmod(x, 2)", "pow(x, 2)", "hash(x)", "id(x)", "type(x)", "getattr(x, 'a')",
    "getattr(x, 'a', 1)", "setattr(x, 'a', 1)", "hasattr(x, 'a')", "n: int = x", "n: str = x", "n: C = x", "n: int | None = x", "n: list[int] = x", "li.append(x)",
    "takes(x)", "C(x)", "math.sqrt(x)", "s.startswith(x)", "li[x]", "s[x]", "d[x]", "a, b = x", "a, *b = x", "[*x]", "{**x}", "with x: pass", "{x}", "{x: 1}",
    "xs[0] + 1", "xs[0].a", "xs[0]()", "d['k'] + 1", "d['k']['j']", "[q + 1 for q in xs]", "[q for q in x]", "json.loads(s)['a']", "x.a.b", "x[0][1]",
    "print(xs)", "print(d)", "print([x])", "print({'a': x})", "print((1, x))", "str(xs)", "f'{xs}'", "sorted(xs)", "max(xs)", "sum(xs)", "all(xs)", "xs.index(1)",
    "xs.count(1)", "xs.remove(1)", "xs.sort()", "xs == xs", "d == d", "xs < xs", "(1, x) == (1, x)", "1 in xs", "set(xs)",
    "if x is not None:\n        x + 1", "if isinstance(x, dict):\n        x['k'] + 1", "if isinstance(x, list):\n        for q in x: q.a",
    "if isinstance(x, dict):\n        print(x)", "if isinstance(x, int):\n        x = xs[0]\n        x + 1",
]
ALLOWED = [
    "r = x", "r = [x]", "r = (x, 1)", "r = {'a': x}", "r = [x, *xs]", "xs.append(x)", "xs[0] = x", "d['k'] = x", "takes_any(x)", "json.dumps(x)", "copy.copy(x)", "return x",
    "x is None", "x is not None", "isinstance(x, int)", "isinstance(x, (int, str))", "isinstance(x, C)", "narrow(int, x) + 1", "narrow(C, x).v", "narrow(dict, x)['k']",
    "len(xs)", "len(d)", "xs[0]", "d['k']", "xs + xs", "xs[:]", "xs.reverse()", "for q in xs: pass", "for k, q in d.items(): pass", "if xs: pass", "list(xs)", "xs[0] is None",
    "print([1, 2])", "print({'a': 1})", "print((1, 'a'))", "sorted([1, 2.5])", "print([len(s), i])", "takes_any([1, 2])",
    "match x:\n        case int(): pass\n        case C(): pass\n        case None: pass\n        case _: pass",
    "match x:\n        case [a, *b]: pass\n        case {'a': a}: pass\n        case _: pass",
    "if isinstance(x, int):\n        x + 1", "if isinstance(x, dict):\n        x['k']\n        len(x)", "if not isinstance(x, dict):\n        return None\n    x['k']",
]
# Allowed in dynamic code alone, where a pattern is a test, a literal's too, and a test of several types counts
DYNAMIC_ONLY = [
    "match x:\n        case 1: x + 1\n        case _: pass", "match x:\n        case {'a': 1}: pass\n        case _: pass",
    "match x:\n        case 'a' | 'b': x.upper()\n        case _: pass", "if isinstance(x, (int, float)):\n        x + 1 > 2",
    "if isinstance(x, (int, str)):\n        print(x)", "if isinstance(x, (list, tuple)):\n        x[0]\n        len(x)",
]
PROGRAM = """from __future__ import annotations
import copy
import json
import math
from typing import Any
from snakehead.types import narrow


class C:
    def __init__(self, v: int) -> None:
        self.v: int = v


def takes(n: int) -> None:
    pass


def takes_any(n: Any) -> None:
    pass


def f(x: Any, xs: list[Any], d: dict[str, Any], s: str, i: int, li: list[int]) -> Any:
    {code}
    return None


def main() -> None:
    f(1, [1], {}, "", 1, [1])


if __name__ == "__main__":
    main()
"""

MARKED = CASES / "marked.txt"
MARKED_HEAD = """# snakehead: mode=python
from __future__ import annotations
from typing import Any
import json
from snakehead.types import narrow


class C:
    def __init__(self, v: int) -> None:
        self.v: int = v

    def m(self) -> int:
        return 1


def ti(n: int) -> None:
    pass


def tis(n: int | str) -> None:
    pass


def ta(n: Any) -> None:
    pass


"""

# A project file, options, and what the error says
WRONG = [
    ('[lints]\nalways-raise = "error"', [], "there is no always-raise in [lints]: did you mean always-raises?"),
    ('[lints]\nalways-raises = "on"', [], 'always-raises in [lints] takes "error", "warn" or "off", not "on"'),
    ('[lints]\nalways-raises = true', [], "always-raises in [lints] takes a string, not true or false"),
    ('[lints]\nalways-raises = "off"\n[lints]\ncpython-diff = "off"', [], "[lints] is given twice: first in line 1"),
    ('[lints]\npedantic = "yes"', [], "pedantic in [lints] takes true or false, not a string"),
    ("", ['--config=lints.unused-ignore="yes"'], 'unused-ignore in [lints] takes "error", "warn" or "off", not "yes"'),
    ("", ['--config=lints.pedantic="error"'], "pedantic in [lints] takes true or false, not a string"),
]


def run(snakehead: Path, cmd: str, *argv: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run([str(snakehead), cmd, *argv], capture_output=True, text=True, encoding="utf-8", cwd=ROOT,
                          stdin=subprocess.DEVNULL)


def outputs(snakehead: Path, case: Path) -> str:
    rel = case.relative_to(ROOT).as_posix()
    own = re.findall(r"^# pedantic_test: (.*)$", case.read_text(encoding="utf-8"), re.M)
    out = []
    for options in [[], ["--pedantic"], *(["--pedantic", *line.split()] for line in own)]:
        r = run(snakehead, "check", "-X", "no-ast-compare", rel, *options)
        # (a module found by paths in [build] is named by its whole path)
        # (on Windows with both kinds of slash)
        said = re.sub(r"^\S+\.py(?=:\d)", lambda m: m[0].replace("\\", "/"), r.stderr, flags=re.M)
        said = said.replace(f"{ROOT.as_posix()}/", "").replace("/./", "/")
        out.append(f"$ {' '.join(options) or '(no option)'}\n{said}exit {r.returncode}\n")
    return "\n".join(out)


def marked(snakehead: Path, tmp: str, case: str) -> str | None:
    """What is wrong with the reports of a program of marked.txt."""
    head, body = case.split("\n", 1)
    name, *how = head.split()
    source = body if "raw" in how else MARKED_HEAD + body
    path = Path(tmp) / f"marked_{name}.py"
    path.write_text(source, encoding="utf-8")
    r = run(snakehead, "check", "-X", "no-ast-compare", str(path), *([] if "none" in how else ["--pedantic"]))
    left = [(int(m[1]), m[2]) for m in re.finditer(rf"^{re.escape(str(path))}:(\d+):\d+: (.*(?:error|warning).*)$", r.stderr, re.M)]
    if r.returncode != 0 and not left:
        return f"{name}: exit {r.returncode}\n{r.stderr}"
    wrong = []
    for number, line in enumerate(source.split("\n"), 1):
        for want in line.split("#! ", 1)[1].split(" && ") if "#! " in line else []:
            tag, _, text = want.partition(" ")
            hit = next((g for g in left if g[0] == number and (tag == "error" or f"[{tag}]" in g[1]) and text in g[1]), None)
            if hit is None:
                wrong.append(f"no report of `{want}` on line {number}: {line.strip()}")
            else:
                left.remove(hit)
    wrong += [f"line {number}: {text}" for number, text in left]
    return "\n  ".join([f"marked.txt, {name}:", *wrong]) if wrong else None


def generated(snakehead: Path, case: Path, options: list[str]) -> dict[str, bytes] | str:
    """The C++ of a program with its source map, and the types inference found; or the error."""
    with tempfile.TemporaryDirectory() as tmp:
        r = run(snakehead, "emit", "cpp", str(case), "-o", tmp, *options)
        shown = run(snakehead, "check", "-X", "no-ast-compare", "--report=types", str(case), *options)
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
        off = [f'--config=lints.{t}="off"' for t in TAGS]
        warn = ["--pedantic", *(f'--config=lints.{t}="warn"' for t in TAGS)]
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
            (Path(tmp) / "snakehead.toml").write_text(text + "\n", encoding="utf-8")
            r = run(args.snakehead, "check", "-X", "no-ast-compare", str(program), *options)
            if r.returncode == 0 or error not in r.stderr:
                print(f"FAIL {text!r} {options}: expected an error with {error!r}, got (exit {r.returncode})\n{r.stderr}")
                failed += 1
        def operation(job: tuple[int, str, bool, bool]) -> str | None:
            """What is wrong with the answer for an operation, in typed code and in dynamic code with the option."""
            k, code, allowed, in_typed = job
            for mark, options in (("# typed", []), ("# snakehead: mode=python", ['--config=lints.unchecked-any="error"'])):
                if not (options or in_typed):
                    continue
                path = Path(tmp) / f"op{k}.py"
                path.write_text(f"{mark}\n" + PROGRAM.replace("{code}", code), encoding="utf-8")
                (Path(tmp) / "snakehead.toml").write_text("", encoding="utf-8")
                r = run(args.snakehead, "check", "-X", "no-ast-compare", str(path), *options)
                if (r.returncode == 0) != allowed or (options and not allowed and "[unchecked-any]" not in r.stderr):
                    return f"{code!r} ({mark}): expected it to be {'allowed' if allowed else 'refused'}, got (exit {r.returncode})\n{r.stderr}"
                # the words are typed code's, where that has some for an Any there
                text = "an Any value must be narrowed before "
                if not options:
                    typed = r.stderr
                elif in_typed and text in typed and text not in r.stderr and "the Any values in " not in r.stderr:
                    return f"{code!r}: typed code says\n{typed}and dynamic code\n{r.stderr}"
            return None

        (Path(tmp) / "snakehead.toml").write_text("", encoding="utf-8")
        operations = [(k, code, k >= len(REFUSED), k < len(REFUSED + ALLOWED)) for k, code in enumerate(REFUSED + ALLOWED + DYNAMIC_ONLY)]
        programs = re.split(r"^=== ", MARKED.read_text(encoding="utf-8"), flags=re.M)[1:]
        with ThreadPoolExecutor(4) as pool:
            for wrong in [*pool.map(operation, operations), *pool.map(lambda c: marked(args.snakehead, tmp, c), programs)]:
                if wrong is not None:
                    print(f"FAIL {wrong}")
                    failed += 1
    if args.update:
        print(f"updated {CASES}")
    total = 2 * len(cases) + len(WRONG) + len(operations) + len(programs)
    print(f"{total - failed} of {total} checks of --pedantic as expected")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
