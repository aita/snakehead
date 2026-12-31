# SPDX-License-Identifier: MIT
"""Loops the rewrite `spread` writes out (docs/design/hir-opt.md), against CPython, on random programs.

    python tests/spread_fuzz_test.py [--count N] [--seed S] [-j J]

Each program loops over itertools.chain() and pairwise(), with break, continue, return, else, exceptions,
try/finally, comprehensions and lists changed meanwhile, and is run typed and as dynamic code, compiled and on the
register VM. At least half of its loops must have been written out.
"""
from __future__ import annotations

import argparse
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from int_fuzz_test import SNAKEHEAD
from oracle import require_oracle

TYPES = {"int": ["1", "7", "-3", "10**30", "0"], "str": ["'a'", "''", "'日本'", "'zz'"], "float": ["1.5", "-0.0", "2.0"], "tuple[int, str]": ["(1, 'x')", "(2, '')"], "Box": ["Box(1)", "Box(5)"]}


def lst(r: random.Random, t: str) -> str:
    return "[" + ", ".join(r.choice(TYPES[t]) for _ in range(r.randrange(5))) + "]"


def body(r: random.Random, depth: int, var: str, names: list[str], fn: bool) -> list[str]:
    out = []
    for _ in range(r.randrange(1, 4)):
        k = r.randrange(9)
        c = f"n % {r.randrange(2, 5)} == {r.randrange(2)}"
        if k == 0:
            out += [f"if {c}:", "    n += 1", "    break"]
        elif k == 1:
            out += [f"if {c}:", "    n += 1", "    continue"]
        elif k == 2 and fn:
            out += [f"if {c}:", "    return n"]
        elif k == 3:
            out += [f"if {c} and 0 < len({names[0]}) < 12:", f"    {names[0]}.append({names[0]}[0])"]
        elif k == 4:
            out += [f"if {c} and len({names[0]}) > 0:", f"    {names[0]}.pop()"]
        elif k == 5:
            out += [f"if {c}:", "    raise ValueError(str(n))"]
        elif k == 6:
            out += ["try:", "    n += 1", f"    if {c}:", "        " + r.choice(["break", "continue"]), "finally:", "    n += 2"]
        elif k == 7:
            out += [f"{names[0]} = {names[-1]}" ]
        elif k == 8:
            src = r.choice(names)
            out += [f"print([(q, n) for q in itertools.chain({names[0]}, {src}) if n % 3 != 1], len([0 for q, w in itertools.pairwise({src})]))"]
        elif depth < 2:
            out += loop(r, depth + 1, names, fn)
        out += [f"print({var}, n)"]
    return out


def loop(r: random.Random, depth: int, names: list[str], fn: bool) -> list[str]:
    v = f"v{depth}"
    if r.random() < .5:
        srcs = [r.choice(names + ["say(%s)" % r.choice(names)]) for _ in range(r.randrange(1, 5))]
        head = f"for {v} in itertools.chain({', '.join(srcs)}):"
        shown = v
    elif r.random() < .5:
        head, shown = f"for {v}, w{depth} in itertools.pairwise({r.choice(names + ['say(%s)' % names[0]])}):", f"{v}, w{depth}"
    else:
        head, shown = f"for p{depth} in itertools.pairwise({r.choice(names)}):", f"p{depth}"
    out = [head] + ["    n += 1", "    if n > 300:", "        return n"] + ["    " + x for x in body(r, depth, shown, names, fn)]
    if r.random() < .4:
        out += ["else:", "    n += 5", "    print('else')"]
    return out


def program(seed: int) -> str:
    """The text of one."""
    r = random.Random(seed)
    text: list[str] = []
    emit = text.append
    emit("import itertools\n\n\nclass Box:\n    def __init__(self, v: int) -> None:\n        self.v = v\n\n    def __repr__(self) -> str:\n        return f'Box({self.v})'\n\n")
    calls = []
    for i in range(12):
        t = r.choice(list(TYPES))
        names = ["a", "b"]
        emit(f"def say{i}(x: list[{t}]) -> list[{t}]:\n    print('say', len(x))\n    return x\n\n")
        emit(f"def f{i}(a: list[{t}], b: list[{t}]) -> int:\n    n = 0")
        for l in loop(r, 0, names, True):
            emit("    " + l.replace("say(", f"say{i}("))
        emit("    return n\n\n")
        calls += [(i, lst(r, t), lst(r, t), t) for _ in range(6)]
    emit("def main() -> None:")
    for i, a, b, t in calls:
        emit(f"    p{i}: list[{t}] = {a}\n    q{i}: list[{t}] = {b}" if calls.index((i, a, b, t)) % 6 == 0 else f"    p{i} = {a}\n    q{i} = {b}")
        emit(f"    try:\n        print('=', f{i}(p{i}, q{i}), p{i}, q{i})\n    except ValueError as e:\n        print('ValueError', e, p{i}, q{i})")
    emit("\n\nmain()")
    return "\n".join(text) + "\n"


def said(*command: str, cwd: Path) -> str:
    done = subprocess.run(command, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8", timeout=300)
    return done.stdout


def one(seed: int) -> tuple[list[str], int, int]:
    """What differs, and how many of the loops were written out."""
    bad: list[str] = []
    with tempfile.TemporaryDirectory() as made:
        d = Path(made)
        text = program(seed)
        for name, first in (("typed", ""), ("untyped", "# snakehead: dynamic\n")):
            (d / f"{name}.py").write_text(first + text, encoding="utf-8")
        want = said(sys.executable, "typed.py", cwd=d)
        for name in ("typed", "untyped"):
            for how, command in (("compiled", ["run", f"{name}.py"]), ("on the VM", ["vm", f"{name}.py", "-o", "a.shbc", "--run"])):
                got = said(str(SNAKEHEAD), *command, cwd=d)
                if got != want:
                    bad.append(f"seed {seed}, {name}, {how}: not CPython's output:\n{got[-600:]}")
        met = [x for x in said(str(SNAKEHEAD), "check", "--opts", "typed.py", cwd=d).splitlines() if "spread: a loop over" in x]
    return bad, sum("not rewritten" not in x for x in met), len(met)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--count", type=int, default=8)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("-j", type=int, default=2)
    args = ap.parse_args()
    require_oracle("tests/spread_fuzz_test.py")
    with ThreadPoolExecutor(args.j) as pool:
        found = list(pool.map(one, range(args.seed, args.seed + args.count)))
    for bad, _, _ in found:
        print("".join(f"FAIL {b}\n" for b in bad), end="")
    written, met = sum(w for _, w, _ in found), sum(m for _, _, m in found)
    ok = not any(bad for bad, _, _ in found) and 2 * written >= met > 0
    print(f"{args.count} programs, {written} of {met} loops written out: {'ok' if ok else 'FAILED'}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
