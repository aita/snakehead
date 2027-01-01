# SPDX-License-Identifier: MIT
"""Loops the rewrite `spread` writes out (docs/design/hir-opt.md), against CPython, on random programs.

    python tests/spread_fuzz_test.py [--count N] [--seed S] [-j J]

Each program loops over a deque, forwards and backwards, and over itertools' chain(), pairwise(), takewhile(),
accumulate(), islice(), cycle(), count() and repeat(), map(), filter(), zip() and reversed(), one in another too, and calls
functools.reduce(), with functions that raise StopIteration too, break, continue, return, else, exceptions,
try/finally, comprehensions and lists changed meanwhile, and is run typed and as dynamic code, compiled and on the
register VM. At least half of its loops must have been written out.
"""
from __future__ import annotations

import argparse
import random
import re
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
        k = r.randrange(12)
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
        elif k == 9:
            out += [f"print(functools.reduce({r.choice(['step', 'lambda p, q: q', 'lambda p, q: p'])}, {r.choice(names)}{r.choice(['', ', b[0]'])}))"]
        elif depth < 2:
            out += loop(r, depth + 1, names, fn)
        out += [f"print({var}, n)"]
    return out


def limit(r: random.Random) -> str:
    return r.choice(["0", "1", "3", "7", "None", "n", "n % 4", "3 - n", "-1", "10**30"])


def source(r: random.Random, names: list[str], depth: int = 0) -> str:
    """The text of an iterable of the lists' elements."""
    a = r.choice(names + ["say(%s)" % r.choice(names)])
    k = r.randrange(12 if depth < 2 else 1)
    if k == 1:
        return f"itertools.takewhile({r.choice(['lambda q: True', 'lambda q: q != a[-1]', 'test', 'lambda q: test(q)'])}, {source(r, names, depth + 1)})"
    if k == 2:
        return f"itertools.accumulate({source(r, names, depth + 1)}, {r.choice(['lambda p, q: q', 'lambda p, q: p', 'step', 'lambda p, q: step(q, p)'])})"
    if k == 3:
        return f"itertools.accumulate({a}, {r.choice(['lambda p, q: q', 'step'])}, initial=b[0])"
    if k == 4:
        return f"itertools.islice({source(r, names, depth + 1)}, {limit(r)})"
    if k == 5:
        step = r.choice(["", ", None", ", 1", ", 2", ", 3", ", 0"])
        return f"itertools.islice({source(r, names, depth + 1)}, {limit(r)}, {limit(r)}{step})"
    if k == 6:
        return f"itertools.cycle({a})"
    if k == 7:
        return f"itertools.repeat({names[0]}[0]{r.choice(['', ', 3', ', n % 5', ', 2 - n'])})"
    if k == 8:
        return f"itertools.chain({a}, {r.choice(names)})"
    if k == 9:
        xs = "cycle"
        while "cycle" in xs or "repeat" in xs:   # (one without an end may have none that the function takes)
            xs = source(r, names, depth + 1)
        return f"filter({r.choice(['lambda q: q != a[0]', 'test', 'lambda q: test(q)', 'again[-1]'])}, {xs})"
    if k == 10:
        return f"map({r.choice(['lambda q: q', 'lambda q: step(q, q)', 'same'])}, {source(r, names, depth + 1)})"
    if k == 11:
        return f"reversed({a})"
    return a


def counted(r: random.Random) -> str:
    """The text of an iterable of ints."""
    one = f"itertools.count({r.choice(['', '5', 'n', '10**30', 'n, -3', '2, n'])})"
    two = r.choice(["itertools.takewhile(lambda q: q % 7 != 6, ONE)", "itertools.islice(ONE, 2, 9, 3)", "itertools.accumulate(ONE)", "ONE",
                    "itertools.accumulate(ONE, lambda p, q: p * 2 - q)", "itertools.takewhile(lambda q: 60 // (q % 5) != 20, ONE)"])
    return two.replace("ONE", one)


def on_deque(r: random.Random, depth: int, names: list[str], fn: bool) -> list[str]:
    d, v = f"d{depth}", f"v{depth}"
    held = r.choice([d, f"reversed({d})", f"itertools.takewhile(test, {d})"])
    change = r.choice(["append(a[0])", "pop()", "popleft()", "rotate(1)", "rotate(0)", "reverse()", "clear()", "appendleft(b[0])"])
    out = [f"{d} = deque({r.choice(names)})", f"for _ in range({r.randrange(3)}):", f"    {d}.appendleft({names[0]}[0])", f"for {v} in {held}:"]
    out += ["    " + x for x in ["n += 1", "if n > 300:", "    return n"] + body(r, depth, v, names, fn)]
    if r.random() < .5:
        when = r.choice([f"n % 4 == {r.randrange(4)}", f"{v} == {d}[-1]", f"{v} == {d}[0]"])   # (often at the last one)
        out += [f"    if len({d}) > 0 and {when}:", f"        {d}.{change}"]
    return out + [f"print({d})"]


def loop(r: random.Random, depth: int, names: list[str], fn: bool) -> list[str]:
    v = f"v{depth}"
    k = r.random()
    if k < .15:
        return on_deque(r, depth, names, fn)
    if k < .5:
        head, shown = f"for {v} in {source(r, names)}:", v
    elif k < .55:
        head = f"for {v}, w{depth}, u{depth} in zip({', '.join(r.choice(names + ['say(%s)' % r.choice(names)]) for _ in range(3))}):"
        shown = f"{v}, w{depth}, u{depth}"
    elif k < .62:
        v = f"i{depth}"
        head, shown = f"for {v} in {counted(r)}:", v
    elif k < .8:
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
    emit("import functools\nimport itertools\nfrom collections import deque\nfrom collections.abc import Callable\n\n\nclass Box:\n    def __init__(self, v: int) -> None:\n        self.v = v\n\n    def __repr__(self) -> str:\n        return f'Box({self.v})'\n\n    def __eq__(self, o: object) -> bool:\n        return isinstance(o, Box) and self.v == o.v\n\n")
    calls = []
    for i in range(12):
        t = r.choice(list(TYPES))
        names = ["a", "b"]
        lines = loop(r, 0, names, True)
        if any("accumulate(" in l for l in lines):   # (whose elements are ints, floats or strs)
            t = r.choice(["int", "float", "str"])
        emit(f"def say{i}(x: list[{t}]) -> list[{t}]:\n    print('say', len(x))\n    return x\n\n")
        emit(f"def test{i}(x: {t}) -> bool:\n    print('test', x)\n    if x == {r.choice(TYPES[t])}:\n        raise {r.choice(['StopIteration', 'StopIteration', 'KeyError(1)'])}\n    return x != {r.choice(TYPES[t])}\n\n")
        emit(f"def same{i}(x: {t}) -> {t}:\n    if x == {r.choice(TYPES[t])}:\n        raise StopIteration(1)\n    return x\n\n")
        emit(f"again{i}: list[Callable[[{t}], bool]] = [test{i}]\n\n")
        emit(f"def step{i}(x: {t}, y: {t}) -> {t}:\n    print('step', x, y)\n    return y\n\n")
        emit(f"def f{i}(a: list[{t}], b: list[{t}]) -> int:\n    n = 0")
        for l in lines:
            for name in ("say", "test", "step", "same", "again"):
                l = re.sub(rf"\b{name}\b", f"{name}{i}", l)
            emit("    " + l)
        emit("    return n\n\n")
        calls += [(i, lst(r, t), lst(r, t), t) for _ in range(6)]
    # (a function each: what a function of dynamic code has for its calls takes registers of the VM, which has 256 for one)
    for k, (i, a, b, t) in enumerate(calls):
        if k % 6 == 0:
            emit(f"def main{i}() -> None:")
        emit(f"    p{i}: list[{t}] = {a}\n    q{i}: list[{t}] = {b}" if k % 6 == 0 else f"    p{i} = {a}\n    q{i} = {b}")
        emit(f"    try:\n        print('=', f{i}(p{i}, q{i}), p{i}, q{i})\n    except (ValueError, IndexError, TypeError, RuntimeError, OverflowError, ZeroDivisionError, KeyError, StopIteration) as e:\n        print(type(e).__name__, e, p{i}, q{i})")
    emit("\n")
    for i in range(12):
        emit(f"main{i}()")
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
        for name, first in (("typed", ""), ("untyped", "# snakehead: mode=python, cpython-may-diff-warnings=off\n")):
            (d / f"{name}.py").write_text(first + text, encoding="utf-8")
        want = said(sys.executable, "typed.py", cwd=d)
        for name in ("typed", "untyped"):
            for how, command in (("compiled", ["run", "--native", f"{name}.py"]), ("on the VM", ["run", f"{name}.py"])):
                got = said(str(SNAKEHEAD), *command, cwd=d)
                if got != want:
                    bad.append(f"seed {seed}, {name}, {how}: not CPython's output:\n{got[-600:]}")
        met = [x for x in said(str(SNAKEHEAD), "check", "--report=rewrites", "typed.py", cwd=d).splitlines() if "spread: a loop over" in x]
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
