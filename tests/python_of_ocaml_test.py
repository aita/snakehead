# SPDX-License-Identifier: MIT
"""Modules of the compiler that python_of_ocaml translates (compiler/ocaml/tools/python_of_ocaml) against the OCaml
they come from: format_parse.ml (the format languages), bigint.ml and lexer.ml, with all that these use; and
tests/questions/stdlib_q.ml, the standard library and the modules Set.Make, Map.Make and Hashtbl.Make give. The same
questions and programs are given to both, and the answers must be the same.

    dune build ./compiler/ocaml/tools ./compiler/ocaml/tests/tokens ./compiler/ocaml/src/cli/main.exe
    python tests/python_of_ocaml_test.py               # the Python under CPython
    python tests/python_of_ocaml_test.py --compiled    # and compiled by Snakehead (the release profile)
"""
from __future__ import annotations

import argparse
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from checker_parts_test import PERCENTS, SPECS, TEMPLATES, damaged_text
from lexer_test import CASES, damaged

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / "compiler" / "ocaml" / "tools" / "python_of_ocaml"
BUILD = ROOT / "_build" / "default" / "compiler" / "ocaml"
PROGRAMS = ("run_format", "run_big", "run_lexer")
OPS = ["add", "sub", "mul", "div", "mod", "tdiv", "cmp", "shl", "shr", "pow", "not", "wrap", "bits", "float", "hex", "int"]

# A float is written by the C library's printf, and Windows' writes another decimal than Python's for
# the same double (and three digits of exponent). Both parse to the same number: compare the value,
# written by Python.
FLOAT_TEXT = re.compile(rb"[+-]?(?:\d+\.\d*|\.\d+)(?:[eE][+-]?\d+)?")


def canonical_float(line: bytes) -> bytes:
    def one(m: re.Match[bytes]) -> bytes:
        try:
            return format(float(m.group(0)), ".17e").encode()
        except ValueError:
            return m.group(0)
    return FLOAT_TEXT.sub(one, line)


def same_number(a: bytes, b: bytes) -> bool:
    if a == b:
        return True
    return b"\n".join(canonical_float(x) for x in a.split(b"\n")) == b"\n".join(canonical_float(y) for y in b.split(b"\n"))


def format_questions(n: int) -> str:
    rng = random.Random(7)
    languages = [("template", TEMPLATES, "{}[].!:0ar é"), ("percent", PERCENTS, "%()*.-+ #05dsfxché\0"), ("spec", SPECS, "<>=^+- z#0,_.5dsfnxc%é")]
    asked = [(what, t) for what, texts, _ in languages for t in texts]
    asked += [(what, damaged_text(rng, texts, letters)) for _ in range(n) for what, texts, letters in languages]
    fields = ["%s", "%r", "%a", "%%", "a", "%5s", "%-05s", "%.2s", "%100s", "%.123r", "%d", "é", "%*s", "%(x)s"]
    asked += [("fstring", "".join(rng.choices(fields, k=rng.randint(0, 4)))) for _ in range(n)]
    return "".join(f"{what} {t.encode().hex()}\n" for what, t in asked)


def big_questions(n: int) -> str:
    rng = random.Random(3)

    def number() -> int:
        k = rng.choice([1, 3, 29, 30, 31, 59, 60, 61, 62, 63, 64, 65, 90, 128, 300])
        return rng.choice([rng.randrange(2**k), 2**k, 2**k - 1, 2**k + 1]) * rng.choice([1, -1])

    return "".join(f"{rng.choice(OPS)} {number()} {rng.choice([number(), number(), 0])}\n" for _ in range(n))


def translate(to: Path) -> bool:
    dirs = [arg for lib in ("syntax", "hir", "semantic") for arg in ("-I", f"{lib}={next((BUILD / 'src' / lib).glob('.*.objs')) / 'byte'}")]
    r = subprocess.run([str(BUILD / "tools" / "python_of_ocaml" / "src" / "main.exe"), *dirs, "--runtime", str(TOOL / "runtime" / "ocaml_rt.py"), "-o", str(to), "Format_parse"],
                       cwd=ROOT, capture_output=True, text=True)
    # (what is not translated is listed: the parser's own module among them)
    if not (to / "semantic" / "format_parse.py").is_file():
        print(f"FAIL python_of_ocaml: {r.stdout}{r.stderr}")
        return False
    shutil.copytree(TOOL / "tests" / "harness", to, dirs_exist_ok=True)
    return True


def translate_stdlib(to: Path) -> bool:
    """The standard library's program: a module of its own, so it is written where Python runs it"""
    objs = next((BUILD / "tools" / "python_of_ocaml" / "tests" / "questions" / ".stdlib_q.objs").glob("byte"))
    r = subprocess.run([str(BUILD / "tools" / "python_of_ocaml" / "src" / "main.exe"), "-I", f"={objs}", "--runtime", str(TOOL / "runtime" / "ocaml_rt.py"),
                        "-o", str(to), "Stdlib_q"], cwd=ROOT, capture_output=True, text=True)
    if not (to / "stdlib_q.py").is_file():
        print(f"FAIL python_of_ocaml stdlib_q: {r.stdout}{r.stderr}")
        return False
    if r.returncode != 0:
        print(f"FAIL python_of_ocaml stdlib_q, not translated: {r.stdout}{r.stderr}")
        return False
    return True


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--compiled", action="store_true", help="the Python compiled by Snakehead as well")
    ap.add_argument("--random", type=int, default=10_000, metavar="N", help="how many random questions of each kind")
    ap.add_argument("--damaged", type=int, default=1000, metavar="N", help="how many damaged programs the lexers read")
    args = ap.parse_args()
    ok = True
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(os.cpu_count()) as pool:
        out = Path(tmp)
        python = out / "python"
        if not translate(python):
            return 1
        # (a directory of its own: the translation writes poly.py, which is the one program's)
        stdlib = out / "stdlib"
        if not translate_stdlib(stdlib):
            return 1
        sides = {"cpython": {p: [sys.executable, str(python / f"{p}.py")] for p in PROGRAMS}}
        if args.compiled:
            def build(p: str) -> list[str]:
                r = subprocess.run([str(BUILD / "src" / "cli" / "main.exe"), "build", "--release", "--no-cpython-may-diff-warnings", "--runtime", str(ROOT / "runtime"),
                                    "-o", str(out / "build" / p), str(python / f"{p}.py")], cwd=ROOT, capture_output=True, text=True)
                if r.returncode != 0:
                    print(f"FAIL snakehead build {p}: {r.stdout}{r.stderr}")
                    return []
                return [str(ROOT / r.stdout.splitlines()[-1])]

            sides["compiled"] = dict(zip(PROGRAMS, pool.map(build, PROGRAMS)))
            if not all(sides["compiled"].values()):
                return 1

        questions = {"run_format": format_questions(args.random), "run_big": big_questions(args.random * 3)}
        ocaml = {"run_format": BUILD / "tools" / "python_of_ocaml" / "tests" / "questions" / "format.exe", "run_big": BUILD / "tools" / "python_of_ocaml" / "tests" / "questions" / "big.exe"}
        for p, text in questions.items():
            (out / p).write_bytes(text.encode())
            subprocess.run([str(ocaml[p]), str(out / p), str(out / f"{p}.ocaml"), "1"], check=True)
            want = (out / f"{p}.ocaml").read_bytes().split(b"\n")
            for side, cmds in sides.items():
                r = subprocess.run([*cmds[p], str(out / p), str(out / f"{p}.{side}"), "1"], capture_output=True, text=True)
                got = (out / f"{p}.{side}").read_bytes().split(b"\n") if r.returncode == 0 else []
                wrong = [q for q, a, b in zip(text.splitlines(), want, got) if not same_number(a, b)]
                same = r.returncode == 0 and len(want) == len(got) and not wrong
                ok &= same
                print(f"{'ok' if same else 'FAIL'} {p} {side}: {len(want) - 1} questions, {len(wrong)} differ {wrong[:3]}{r.stderr[-2000:]}")

        # The standard library's program: the same lines printed, by the OCaml and by the Python made from it
        oracle = subprocess.run([str(BUILD / "tools" / "python_of_ocaml" / "tests" / "questions" / "stdlib_q_main.exe")], capture_output=True)
        stdlib_sides = {"cpython": [sys.executable, str(stdlib / "stdlib_q.py")]}
        if args.compiled:
            r = subprocess.run([str(BUILD / "src" / "cli" / "main.exe"), "build", "--release", "--no-cpython-may-diff-warnings", "--runtime", str(ROOT / "runtime"),
                                "-o", str(out / "build" / "stdlib_q"), str(stdlib / "stdlib_q.py")], cwd=ROOT, capture_output=True, text=True)
            if r.returncode != 0:
                print(f"FAIL snakehead build stdlib_q: {r.stdout}{r.stderr}")
                ok = False
            else:
                stdlib_sides["compiled"] = [str(ROOT / r.stdout.splitlines()[-1])]
        for side, cmd in stdlib_sides.items():
            r = subprocess.run(cmd, cwd=stdlib, capture_output=True)
            want, got = oracle.stdout.split(b"\n"), r.stdout.split(b"\n")
            wrong = next((i for i, (a, b) in enumerate(zip(want, got)) if not same_number(a, b)), None)
            same = r.returncode == oracle.returncode and len(want) == len(got) and wrong is None
            ok &= same
            print(f"{'ok' if same else 'FAIL'} stdlib_q {side}: {len(want) - 1} lines" + ("" if wrong is None else f", line {wrong + 1} differs {want[wrong][:120]!r} {got[wrong][:120]!r}") + r.stderr[-2000:].decode(errors="replace"))

        listed = subprocess.run(["git", "ls-files", "-z", "*.py"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.split("\0")
        programs = [(ROOT / p).read_bytes() for p in listed if p and (ROOT / p).is_file()]
        programs = [*programs, *CASES, *damaged(args.damaged, programs)]
        for i, src in enumerate(programs):
            (out / f"{i}.py").write_bytes(src)
        jobs = os.cpu_count() or 1
        for side, cmd in [("ocaml", [str(BUILD / "tests" / "tokens" / "tokens.exe")]), *((s, c["run_lexer"]) for s, c in sides.items())]:
            def run(job: int) -> str:
                here = out / f"{side}.{job}.list"
                here.write_bytes("".join(f"{out / f'{i}.py'} {out / f'{i}.{side}'}\n" for i in range(job, len(programs), jobs)).encode())
                r = subprocess.run([*cmd, str(here)], capture_output=True, text=True)
                return "" if r.returncode == 0 else r.stdout + r.stderr[-2000:]

            failed = "".join(pool.map(run, range(jobs)))
            if side == "ocaml":
                ok &= failed == ""
                continue
            differ = [i for i in range(len(programs)) if not (out / f"{i}.{side}").exists() or not same_number((out / f"{i}.{side}").read_bytes(), (out / f"{i}.ocaml").read_bytes())]
            ok &= failed == "" and not differ
            print(f"{'ok' if failed == '' and not differ else 'FAIL'} run_lexer {side}: {len(programs)} programs, {len(differ)} differ {[programs[i][:80] for i in differ[:3]]}{failed}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
