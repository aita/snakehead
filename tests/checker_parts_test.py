# SPDX-License-Identifier: MIT
"""The port of the checker's parts that depend on nothing else of it (compiler/python/hir/folding.py: constant int expressions, and
compiler/python/semantic/ranges.py: the operations on ranges; range_walk.py: the range of every int of a function; format_parse.py: the languages of str.format, % and format specs; jobs_check.py: what a
job may reach; type_ops.py: operations on types) against the OCaml ones (compiler/ocaml/src/semantic/types.ml, ranges.ml, format_parse.ml, jobs_check.ml): the answers to the
questions made here, every operation on the edges of a word and of the tracked bits and on random numbers, and random format strings; what the
constant expressions of the test programs fold to, what keeps each of their functions from being a job, the ranges of their ints, and the operations on their types, alone and in pairs; with ints of any size, of 64 bits and of 32 (compiler/ocaml/tests/checker_parts/parts.ml and
compiler/python/print_checker_parts.py write them).

    python tests/checker_parts_test.py                # the port under CPython
    python tests/checker_parts_test.py --compiled     # and compiled by Snakehead (the release profile)
"""
from __future__ import annotations

import argparse
import os
import random
import re
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OPS = ["add", "sub", "mult", "matmult", "div", "mod", "pow", "lshift", "rshift", "bitor", "bitxor", "bitand", "floordiv"]
SMALL = [-65, -64, -63, -3, -2, -1, 0, 1, 2, 3, 7, 62, 63, 64, 65]
WORDS = SMALL + [s * 2**k + d for k in (31, 32, 53, 62, 63) for s in (-1, 1) for d in (-1, 0, 1) if -2**63 <= s * 2**k + d < 2**63]
LONG = WORDS + [s * 2**k + d for k in (64, 100, 127) for s in (-1, 1) for d in (-1, 0, 1)] + [10**400, 999_990, 1_000_001, -10**400]
ENDS = [-2**127 - 1, -2**127, -2**64, -2**63 - 1, -2**63, -2**62 - 1, -2**62, -1_000_001, -9, -2, -1, 0, 1, 2, 5, 8, 300, 1_000_000, 2**31 - 1, 2**62 - 1, 2**62, 2**63 - 1, 2**63, 2**91 - 2**60, 2**126, 2**127 - 1, 2**127]


def slow(op: str, a: int, b: int) -> bool:
    """A power of so many bits that the OCaml's schoolbook product takes long (some are asked all the same)."""
    return op == "pow" and abs(a) > 1 and 20_000 < a.bit_length() * b <= 1_000_000


def inner(op: str, a: int, b: int) -> int:
    """a op b, or 0 where it is not needed exactly: is a power of it slow?"""
    return {"add": a + b, "sub": a - b, "mult": a * b, "bitor": a | b, "bitxor": a ^ b, "bitand": a & b}.get(op, 0)


TEMPLATES = ["", "{}", "{0}", "{}{}", "{}{0}", "{0}{}", "{x}", "{x.y}", "{x.y.z[1][k].w}", "{x[}", "{x[]}", "{x.}", "{x..y}", "{x[1]y}", "{.x}", "{[0]}", "{0[a:b]}", "{0[a!b}]}", "{0[a{b]}", "{", "}", "{{", "}}", "{{}}", "{{{}}}", "a{b}c", "{!r}", "{!s:>5}", "{!a}", "{!x}", "{!é}", "{!", "{!r",
             "{!rx}", "{:}", "{:>5}", "{:{}}", "{:{}.{}}", "{:{w}}", "{:{w!r}}", "{:{w:5}}", "{:{{}}}", "{:x{}y{}z}", "{:", "{:{", "{:{}", "{:{a", "é{é}é", "{99999999999999999999}", "{4611686018427387904}", "{4611686018427387903}", "{007}", "{0x1}", "{-1}", "{ 0}", "{a b}", "{0}{x}{1}", "{x}{}{y}{}", "{:{0}}", "{0:{}}", "{:é>5}", "{0[é]}", "{a.é}"]
PERCENTS = ["", "%", "%%", "%d", "%5d", "%-5d", "%+d", "% d", "%+ d", "%#x", "%#d", "%05d", "%-05d", "%0d", "%.3f", "%.f", "%.*f", "%*d", "%*.*f", "%-*d", "%5.2s", "%s", "%r", "%a", "%c", "%5c", "%.2c", "%(x)s", "%(x)5.1f", "%(a(b)c)s", "%(x", "%()d", "%()", "%(x)", "%hd", "%ld", "%hhLd", "%l", "%é", "%5é", "a%db%%c%sd", "%y",
            "%.3d", "%.3x", "%#.3g", "%i%u%o%X%e%E%F%g%G", "%99999999999999999999d", "%.99999999999999999999f", "%\0", "%-", "%-+ #0d", "%00005d", "%é%d", "100%", "%(é)s", "% %", "%5%"]
SPECS = ["", "5", "<5", "é<5", "é5", "=5", "==5", "<<", "<", "+", "+d", "-f", " s", "z", "zf", "zd", "#", "#x", "#s", "#c", "+c", "0", "05", "05s", "00", ",", ",d", "_x", ",x", ",b", ",s", ",n", ",c", ",f", ".", ".3", ".3f", ".3d", ".3s", ".f", ".,f", ".3,f", ".3_f", ".3,n", ".,", ".3,d", "d", "f", "s", "n", "c", "%", "q", "é", "dd", "10d5",
         "9223372036854775807", "9223372036854775808", ".9223372036854775808f", "00000000000000000000000001", ">+z#010,.3_f", "\0", "<\0", "\0<", "x<", "<x", "^^^", "5é", "é<é", "\U0001f600^9"]


def damaged_text(rng: random.Random, texts: list[str], letters: str) -> str:
    out = list(rng.choice(texts) + rng.choice(texts))
    for _ in range(rng.randint(0, 3)):
        out.insert(rng.randint(0, len(out)), rng.choice(letters))
        if rng.random() < 0.5:
            out.pop(rng.randrange(len(out)))
    return "".join(out)


def questions(n: int) -> list[str]:
    rng = random.Random(1)
    out = [f"fold {op} {a} {b}" for op in OPS for a in WORDS for b in WORDS]
    out += [f"big {op} {a} {b}" for op in OPS for a in LONG for b in LONG if not slow(op, a, b)] + ["big pow 3 200000", "big pow -2 999999"]
    ranges = [(str(a), str(b)) for i, a in enumerate(ENDS) for b in ENDS[i:]] + [("-inf", str(b)) for b in ENDS] + [(str(a), "inf") for a in ENDS] + [("-inf", "inf")]
    binary = [*OPS, "min", "max", "hull"]
    out += [f"range {op} {lo} {hi} 0 0 -" for op in ("neg", "abs") for lo, hi in ranges]
    out += [f"range pow {lo} {hi} 0 9 {e}" for lo, hi in ranges for e in ("-", -1, 0, 1, 2, 3, 63, 64, 127, 512, 513, 1_000_000, 1_000_001, 2**62)]
    languages = [("template", TEMPLATES, "{}[].!:0ar é"), ("percent", PERCENTS, "%()*.-+ #05dsfxché\0"), ("spec", SPECS, "<>=^+- z#0,_.5dsfnxc%é")]
    out += [f"{what} {t.encode().hex()}" for what, texts, _ in languages for t in texts]
    out += [f"{what} {damaged_text(rng, texts, letters).encode().hex()}" for _ in range(n) for what, texts, letters in languages]
    for _ in range(n):
        near = [rng.choice(WORDS) + rng.randint(-3, 3) for _ in range(3)]
        a, b, c = (max(-2**63, min(2**63 - 1, x)) for x in near)
        out.append(f"fold {rng.choice(OPS)} {a} {b}")
        op, op2 = rng.choice(OPS), rng.choice(OPS)
        if op2 != "pow" or (op in ("add", "sub", "mult", "bitor", "bitxor", "bitand") and not slow("pow", inner(op, a, b), c) and not slow("pow", c, -inner(op, a, b))):
            if not slow(op, a, b):
                out.append(f"nested {op} {a} {b} {op2} {c}")
        (lo, hi), (lo2, hi2) = rng.choice(ranges), rng.choice(ranges)
        out.append(f"range {rng.choice(binary)} {lo} {hi} {lo2} {hi2} {rng.randint(0, 5)}")
        (x, y), (z, w) = (sorted(rng.randint(-2**k, 2**k) for _ in range(2)) for k in (rng.randint(1, 126), rng.randint(1, 126)))
        out.append(f"range {rng.choice(binary)} {x} {y} {z} {w} {rng.randint(0, 9)}")
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    build = ROOT / "_build" / "default" / "compiler" / "ocaml"
    ap.add_argument("--snakehead", type=Path, default=build / "src" / "cli" / "main.exe")
    ap.add_argument("--parts", type=Path, default=build / "tests" / "checker_parts" / "parts.exe")
    ap.add_argument("--compiled", action="store_true", help="the port compiled by Snakehead as well")
    ap.add_argument("--random", type=int, default=20_000, metavar="N", help="how many random questions of each kind")
    args = ap.parse_args()
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")}
    port = str(ROOT / "compiler" / "python" / "print_checker_parts.py")
    sides = {"ocaml": [str(args.parts)], "cpython": [sys.executable, port]}
    if args.compiled:
        r = subprocess.run([str(args.snakehead), "build", "--release", '--config=lints.cpython-may-diff="off"', "--build-dir", str(ROOT / "build" / "compiler" / "python"), port],
                           capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print(f"FAIL snakehead build: {r.stdout}{r.stderr}")
            return 1
        sides["compiled"] = [str(ROOT / r.stdout.splitlines()[-1])]

    ok = True
    refused: Counter[str] = Counter()
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        asked = questions(args.random)
        (out / "questions").write_text("\n".join(asked) + "\n", encoding="utf-8")
        tests = ROOT / "tests"
        # (hosts' and C's functions too: a job reaches none)
        programs = [*sorted((tests / "cases").glob("*.py")), *sorted((tests / "ffi").glob("*.py")), *sorted(p for p in (tests / "hosts").glob("*/*.py") if not p.name.endswith(".stubgen.py")),
                    tests / "checker_parts" / "leaves.py", *sorted((tests / "ranges").glob("*.py")), ROOT / "compiler" / "python" / "run_vmgen.py", ROOT / "compiler" / "python" / "print_passes.py"]

        # (what the program's int holds: the operands of a fold are such)
        narrow = [" ".join(str((int(w) + 2**31) % 2**32 - 2**31) if w.lstrip("-").isdigit() else w for w in q.split(" ")) if q.startswith(("fold", "nested", "big")) else q for q in asked]
        (out / "questions.32").write_text("\n".join(narrow) + "\n", encoding="utf-8")

        def hir(job: tuple[Path, str]) -> Path | None:
            p, size = job
            to = out / f"{p.parent.name}.{p.stem}.{size}.json"
            r = subprocess.run([str(args.snakehead), "emit", "hir", f"--config=build.int={size if size.isdigit() else repr(size)}", '--config=lints.cpython-may-diff="off"', '--config=lints.cpython-diff="off"', str(p), "-o", str(to)], capture_output=True, text=True)
            return to if r.returncode == 0 else None

        with ThreadPoolExecutor(os.cpu_count()) as pool:
            big, small = ([p for p in pool.map(hir, [(p, size) for p in programs]) if p is not None] for size in ("big", "32"))
        print(f"{len(asked)} questions, {len(big)} of {len(programs)} programs, {len(small)} with ints of 32 bits")
        ok &= len(big) > 0 and len(small) > 0
        # (ints of 64 bits: asked of the programs as they are with ints of any size, too)
        sizes = (("big", big, "questions"), ("64", big, "questions"), ("32", small, "questions.32"))

        def answer(job: tuple[str, str, list[str]]) -> str:
            side, tag, what = job
            r = subprocess.run([*sides[side], "--int", tag, *what], capture_output=True, text=True, env=env)
            return "" if r.returncode == 0 else f"FAIL {side} {tag}: {r.stdout[-1000:]}{r.stderr[-3000:]}"

        # (all of them first: none reads what another writes, and one of the port's takes a minute. Its programs in two halves)
        asked_of: list[tuple[str, str, list[str]]] = []
        for tag, written, asking in sizes:
            for side in sides:
                asked_of.append((side, tag, [str(out / asking), str(out / f"{asking}.{side}.{tag}")]))
                for half in range(2):
                    jobs = out / f"{side}.{tag}.{half}.list"
                    jobs.write_text("".join(f"{p} {p}.{side}.{tag}\n" for p in written[half::2]), encoding="utf-8")
                    asked_of.append((side, tag, ["--hir", str(jobs)]))
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            wrong_runs = [e for e in pool.map(answer, asked_of) if e]
        if wrong_runs:
            print("\n".join(wrong_runs))
            return 1
        for tag, written, asking in sizes:
            for side in sides:
                if side == "ocaml":
                    if tag == "big":
                        found = [re.search(r"runs as a job \(submit\(\) at line \d+\), (\w+ \w+ \w+)", line) for p in written for line in Path(f"{p}.ocaml.big").read_text(encoding="utf-8").splitlines()]
                        refused.update(m.group(1) for m in found if m)
                        print("functions no job may be, by why: " + ", ".join(f"{n} {why}" for why, n in refused.most_common()))
                    continue
                differ = same = 0
                for p in [out / asking, *written]:
                    want = Path(f"{p}.ocaml.{tag}").read_text(encoding="utf-8").splitlines()
                    got = Path(f"{p}.{side}.{tag}").read_text(encoding="utf-8").splitlines()
                    wrong = [i for i in range(max(len(want), len(got))) if want[i:i + 1] != got[i:i + 1]]
                    same += len(want) - len(wrong)
                    differ += len(wrong)
                    for i in wrong[:10]:
                        print(f"FAIL {side} {tag}, {(narrow if tag == '32' else asked)[i] if p.name == asking else p.stem}:\n  want {want[i:i + 1]}\n  got  {got[i:i + 1]}")
                print(f"{side}, {'ints of any size' if tag == 'big' else f'ints of {tag} bits'}: {same} answers the same, {differ} differ")
                ok &= differ == 0
    print("checker parts: the same answers" if ok else "checker parts: FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
