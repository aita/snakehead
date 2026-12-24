# SPDX-License-Identifier: MIT
"""The port of the checker's parts that depend on nothing else of it (selfhost/folding.py: constant int expressions, and
selfhost/ranges.py: the operations on ranges) against the OCaml ones (compiler/lib/semantic/types.ml, ranges.ml): the answers to
the questions made here, every operation on the edges of a word and of the tracked bits and on random numbers, and what the constant
expressions of tests/cases' programs fold to; with ints of any size and without (compiler/tests/checker_parts/parts.ml and
selfhost/print_checker_parts.py write them).

    python tests/checker_parts_test.py                # the port under CPython
    python tests/checker_parts_test.py --compiled     # and compiled by Snakehead (the release profile)
"""
from __future__ import annotations

import argparse
import os
import random
import subprocess
import sys
import tempfile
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


def questions(n: int) -> list[str]:
    rng = random.Random(1)
    out = [f"fold {op} {a} {b}" for op in OPS for a in WORDS for b in WORDS]
    out += [f"big {op} {a} {b}" for op in OPS for a in LONG for b in LONG if not slow(op, a, b)] + ["big pow 3 200000", "big pow -2 999999"]
    ranges = [(str(a), str(b)) for i, a in enumerate(ENDS) for b in ENDS[i:]] + [("-inf", str(b)) for b in ENDS] + [(str(a), "inf") for a in ENDS] + [("-inf", "inf")]
    binary = [*OPS, "min", "max", "hull"]
    out += [f"range {op} {lo} {hi} 0 0 -" for op in ("neg", "abs") for lo, hi in ranges]
    out += [f"range pow {lo} {hi} 0 9 {e}" for lo, hi in ranges for e in ("-", -1, 0, 1, 2, 3, 63, 64, 127, 512, 513, 1_000_000, 1_000_001, 2**62)]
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
    build = ROOT / "_build" / "default" / "compiler"
    ap.add_argument("--snakehead", type=Path, default=build / "bin" / "main.exe")
    ap.add_argument("--parts", type=Path, default=build / "tests" / "checker_parts" / "parts.exe")
    ap.add_argument("--compiled", action="store_true", help="the port compiled by Snakehead as well")
    ap.add_argument("--random", type=int, default=20_000, metavar="N", help="how many random questions of each kind")
    args = ap.parse_args()
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")}
    port = str(ROOT / "selfhost" / "print_checker_parts.py")
    sides = {"ocaml": [str(args.parts)], "cpython": [sys.executable, port]}
    if args.compiled:
        r = subprocess.run([str(args.snakehead), "build", "--release", "--no-cpython-may-diff-warnings", "-o", str(ROOT / "build" / "selfhost"), port],
                           capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print(f"FAIL snakehead build: {r.stdout}{r.stderr}")
            return 1
        sides["compiled"] = [str(ROOT / r.stdout.splitlines()[-1])]

    ok = True
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        asked = questions(args.random)
        (out / "questions").write_text("\n".join(asked) + "\n", encoding="utf-8")
        programs = [p for p in sorted((ROOT / "tests" / "cases").glob("*.py")) + [ROOT / "selfhost" / "vmgen.py", ROOT / "selfhost" / "print_passes.py"]]

        def hir(p: Path) -> Path | None:
            to = out / f"{p.stem}.json"
            r = subprocess.run([str(args.snakehead), "hir", "--no-cpython-may-diff-warnings", str(p), "-o", str(to)], capture_output=True, text=True)
            return to if r.returncode == 0 else None

        with ThreadPoolExecutor(os.cpu_count()) as pool:
            written = [p for p in pool.map(hir, programs) if p is not None]
        print(f"{len(asked)} questions, {len(written)} of {len(programs)} programs")
        ok &= len(written) > 0
        for mode in ([], ["--no-bigint"]):
            tag = "wraps" if mode else "big"
            for side, cmd in sides.items():
                jobs = out / f"{side}.{tag}.list"
                jobs.write_text("".join(f"{p} {p}.{side}.{tag}\n" for p in written), encoding="utf-8")
                for what in ([str(out / "questions"), str(out / f"questions.{side}.{tag}")], ["--hir", str(jobs)]):
                    r = subprocess.run([*cmd, *mode, *what], capture_output=True, text=True, env=env)
                    if r.returncode != 0:
                        print(f"FAIL {side} {tag}: {r.stdout[-1000:]}{r.stderr[-3000:]}")
                        return 1
                if side == "ocaml":
                    continue
                differ = same = 0
                for p in [out / "questions", *written]:
                    want = Path(f"{p}.ocaml.{tag}").read_text(encoding="utf-8").splitlines()
                    got = Path(f"{p}.{side}.{tag}").read_text(encoding="utf-8").splitlines()
                    wrong = [i for i in range(max(len(want), len(got))) if want[i:i + 1] != got[i:i + 1]]
                    same += len(want) - len(wrong)
                    differ += len(wrong)
                    for i in wrong[:10]:
                        print(f"FAIL {side} {tag}, {asked[i] if p.name == 'questions' else p.stem}:\n  want {want[i:i + 1]}\n  got  {got[i:i + 1]}")
                print(f"{side}, {'ints that wrap' if mode else 'ints of any size'}: {same} answers the same, {differ} differ")
                ok &= differ == 0
    print("checker parts: the same answers" if ok else "checker parts: FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
