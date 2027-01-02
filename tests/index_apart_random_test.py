# SPDX-License-Identifier: MIT
"""Random programs without hints whose classes take an index of two kinds, or use one field for values of two types, against CPython.

    python tests/index_apart_random_test.py [--snakehead PATH] [--seeds A:B] [--cpp] [-j N] [--keep DIR]

Each has a family of two to four classes: `__getitem__` and `__setitem__` that ask isinstance(i, tuple) in one of several forms,
or take one kind alone, or are left out; fields of the same names that one class fills with a list, another with a dict, an
array or a list of arrays. Functions index their objects with tuples, ints and strs, swap, store several at once, go through
them, and now and then with an index or an object that may be of either, by a method's own name, or by way of what is not
followed: there nothing may be put apart (Semantic.Apart). One more class has a shape where taking the test's other branch
out would say something else (a name, a yield, a `global` that stands there alone), a place in a default or a decorator, a
field that a pattern names, a key in a `%` text, or a `tuple` of the program's own. Where a program raises, it prints what and in which functions.
The register VM runs each; with --cpp the C++ too. At least a fifth must have something apart, or the test says little.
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
FILLS = {
    "list": ("[0.5 * i for i in range(12)]", "self.data[{i}]", "self.data[{i}] = {v}"),
    "dict": ("{{i: 0.5 * i for i in range(12)}}", "self.data[{i}]", "self.data[{i}] = {v}"),
    "array": ("array('d', [0.5 * i for i in range(12)])", "self.data[{i}]", "self.data[{i}] = {v}"),
    "rows": ("[array('d', [r + i]) * 1 for i in range(12)]", "self.data[{i}][0]", "self.data[{i}][0] = {v}"),
}


def indent(lines: list[str], by: int = 1) -> list[str]:
    return ["    " * by + ln for ln in lines]


def extra(r: random.Random) -> tuple[list[str], list[str]]:
    """What stands at the program's top, and at its end: a class of its own, whose shape is one that must not be put apart as it stands, or whose places are where few are."""
    a, b = r.randrange(9), r.choice(['"b"', "2.5", "7", "[1]"])
    test = r.choice(["isinstance(i, tuple)", "isinstance(i, tuple)", "not isinstance(i, tuple)"])
    swap = test.startswith("not")

    def branches(pair: list[str], one: list[str], rest: list[str]) -> list[str]:
        if swap:
            pair, one = one, pair
        if r.randrange(2) and rest == []:
            return [f"if {test}:", *indent(pair), *one]
        return [f"if {test}:", *indent(pair), "else:", *indent(one), *rest]

    def cls(body: list[str]) -> list[str]:
        return [f"class E{r.choice(['', '(object)'])}:", *indent(["def __getitem__(self, i):", *indent(body)]), "", ""]
    tries = ["e = E()", "for w in (lambda: e[1, 2], lambda: e[3], lambda: e[4]):", "    try:", "        print(w())",
             "    except Exception as x:", "        print(type(x).__name__)"]
    calls = r.choice([["e = E()", "print(e[1, 2])", "print(e[3])"], tries])
    shape = r.randrange(9)
    if shape == 0:   # (a name that one branch alone makes the function's own)
        bind = r.choice([["n = len(i)"], ["for n in i:", "    pass"], ["n = 1", "del n"], ["(n := 5)"]])
        other = r.choice([["pass"], ["pass"], ["n = i"]])
        return [], ["n = 'global'", "", "", *cls(branches(bind, other, [f"return {r.choice(['n', '[n]', '(lambda: n)()', '[(lambda n: n)(1), n]', '([n for n in (1, 2)], n)'])} if i != 9 else 0"])), *tries]
    if shape == 1:   # (a global statement in one)
        return [], ["c = 0", "", "", *cls([f"if {'isinstance(i, tuple)' if r.randrange(2) else 'not isinstance(i, tuple)'}:", "    global c", f"    c = {a + 1}", "    return 'first'", "c = 20", "return c"]),
                "e = E()", "print(e[1, 2], c)", "print(e[3], c)"]
    if shape == 2:   # (a yield in one)
        return [], [*cls(branches(["return 'pair'"], [r.choice(["yield i", "yield from [i, i]", "x = yield i"])], [])), "e = E()", "print(list(e[1, 2]), list(e[3]))"]
    if shape == 3:   # (a class pattern, a text, or a hint that names the field)
        named = r.choice([["match o:", "    case B(v=x):", "        return x", "return 'none'"], ["return '{0.v}'.format(o)"], ["return getattr(o, 'v')"], ["return o.v"], ["return hasattr(o, 'v')"]])
        early = ["if k > 5:", "    return"] if r.randrange(3) == 0 else []
        return [], ["class A(object):", *indent(["def __init__(self, k):", *indent([*early, "self.v = [k]"])]), "", "", "class B(A):", *indent(["def __init__(self, k):", *indent([*early, f"self.v = {b}"])]), "", "",
                "def named(o):", *indent(named), "", "", f"print(A(1).v[0] + 1, [B(1).v, {b}], named(B(2)))",
                "try:", f"    print(B({r.choice([2, 7])}).v)", "except AttributeError as x:", "    print(x)"]
    if shape == 4:   # (a key in a text)
        text = r.choice(['"%(a)s"', '"<%(k1)r>"', '"%s"'])
        lines = r.choice([[f"t = {text} % e"], [f"t = {text}", "t %= e"], ["def put(t, o):", "    return t % o", "", "", f"t = put({text}, e)"]])
        return [], ["class E:", "    def __getitem__(self, i):", f"        return {r.choice(['i', '[i, 1]'])}", "", "    def __repr__(self):", "        return 'E'", "", "", "e = E()", "print(e[1])", *lines, "print(t)"]
    if shape == 5:   # (the test's own names are other things)
        again = r.choice([["tuple = int"], ["def isinstance(a, b):", "    return True"], ["class tuple:", "    pass"], ["from math import floor as tuple"], ["isinstance = lambda a, b: False"], ["if True:", "    tuple = str"],
                          ["for tuple in (int, float):", "    pass"], ["def rebound():", "    global tuple", "    tuple = int", "", "", "rebound()"]])
        return again, cls(branches(["return 'pair'"], ["return 'one'"], [])) + (tries if "floor" in again[0] or "class" in again[0] else calls)
    if shape == 6:   # (places in what a def, a class or a handler evaluates)
        return [], [*cls(branches(["return 'pair'"], ["return i"], [])), "e = E()", "", "",
                *r.choice([["def d(x=e[1, 0], y=e[4], *, z=e[5]):", "    return x, y + 1, z + 2", "", "", "print(d(), d(y=1))"],
                           ["def deco(n):", "    def on(f):", "        return f", "    print(n)", "    return on", "", "", "@deco(e[3] + 1)", "def h(x):", "    return x", "", "", "print(h(2), e[2, 2])"],
                           ["class K:", "    x = e[2] + 1", "", "    def m(self, z=e[3], w=e[1, 1]):", "        return z + 1, w", "", "", "print(K.x, K().m())"],
                           ["def t(m, x):", "    match x:", "        case 1 if m[0] == 0:", "            return 'zero'", "        case _:", "            return m[1, 1]", "", "", "print(t(e, 1), t(e, 2))"],
                           ["print((lambda q=e[7]: q + 1)(), [e[i] + 1 for i in range(2)], f'{e[4] + 1}', e[0, 0])"]])]
    if shape == 7 and r.randrange(3) == 0:   # (a test in a def within, whose names it decides on)
        return [], [*cls(["def of(j):", *indent([f"if {test}:", "    k = 1", "else:", f"    {r.choice(['k = 2', 'pass'])}", "return [j, k]"]), "return of(2)"]), *tries]
    if shape == 7:   # (a name that both leave, or neither: may be apart)
        return [], [*cls(branches(["x, y = i", "s = 'pair'"], ["x = i", "s = 'one'"], ["return [s, x]"])), *calls]
    return [], [*cls([f"if {test}:", "    x = 1", "    s = 'first'", "else:", "    s = 'second'", r.choice(["return s", "return s if i != 3 else x", "return [s for x in (1, 2)]"])]), *tries]


def program(seed: int) -> str:
    r = random.Random(seed)
    n = r.randrange(2, 5)
    risky = r.randrange(3) == 0   # (something that nothing may be put apart for)
    out = ["# snakehead: mode=python", "import traceback", "from array import array", "", ""]
    kinds: list[set[str]] = []   # of each class: the kinds of index that it takes
    base: list[int | None] = []
    fills: list[str] = []
    for c in range(n):
        b = r.randrange(c) if c and r.randrange(4) else None
        base.append(b)
        out.append(f"class C{c}{f'(C{b})' if b is not None else r.choice(['', '(object)'])}:")
        fill = r.choice(list(FILLS))
        fills.append(fill)
        make, get, put = FILLS[fill]
        out += indent(["def __init__(self, r):", "    self.r = r", f"    self.data = {make.format()}", "    self.log = []", ""])
        form = r.choice(["both", "both", "both", "pair", "one"] + (["none"] if b is not None else []))
        if form == "none":
            kinds.append(kinds[b] if b is not None else set())
            out += indent([f"def own{c}(self):", "    return self.r", "", ""])
            continue
        kinds.append({"both": {"pair", "one"}, "pair": {"pair"}, "one": {"one"}}[form])
        one, pair = get.format(i="i % 12"), get.format(i="(i[0] + i[1]) % 12")
        two = r.choice(["float", "row"])   # (what an index alone gives)
        one = one if two == "float" else f"[{one}, 1.0]"
        note = ["self.log.append(1)"] if r.randrange(2) else []
        body = {"both": r.choice([
            ["if isinstance(i, tuple):", f"    return {pair}", "else:", f"    return {one}"],
            ["if isinstance(i, tuple):", f"    return {pair}", f"return {one}"],
            ["if not isinstance(i, tuple):", f"    return {one}", "x, y = i", f"return {get.format(i='(x + y) % 12')}"],
            [f"return {pair} if isinstance(i, tuple) else {one}"],
            ["if isinstance(i, tuple) and i[0] == 11:", "    raise KeyError(i)", "if isinstance(i, tuple):", f"    return {pair}", "elif i == 11:", "    raise ValueError(i)", f"return {one}"],
        ]), "pair": ["x, y = i", f"return {get.format(i='(x * 2 + y) % 12')}"], "one": [f"return {one}"]}[form]
        out += indent(["def __getitem__(self, i):", *indent(note + body), ""])
        sone, spair = put.format(i="i % 12", v="v"), put.format(i="(i[0] + i[1]) % 12", v="v")
        body = {"both": r.choice([
            ["if isinstance(i, tuple):", f"    {spair}", "else:", f"    {sone}"],
            ["if not isinstance(i, tuple):", f"    {sone}", "    return", f"{spair}"],
        ]), "pair": ["x, y = i", put.format(i="(x * 2 + y) % 12", v="v")], "one": [sone]}[form]
        out += indent(["def __setitem__(self, i, v):", *indent(note + body), "", "def total(self):",
                       f"    return sum([{get.format(i='k')} for k in range(12)]) + len(self.log)", "", ""])
    out += ["def shown(x):", "    return round(x, 3) if isinstance(x, float) else x", "", ""]
    calls = []
    for f in range(r.randrange(3, 7)):
        c = r.randrange(n)
        own = [c] if r.randrange(3) else [d for d in range(n) if kinds[d] == kinds[c]]
        ks = sorted(kinds[c])
        lines = ["t = []"]
        for _ in range(r.randrange(1, 5)):
            k = r.choice(ks)
            i, j = (r.choice(["(a, 1)", "(2, a)", "(a, a + 1)"]), r.choice(["(3, a)", "(a, 4)"])) if k == "pair" else (r.choice(["a", "a + 1", "3"]), r.choice(["5", "a + 2"]))
            i, j = i.strip("()"), j.strip("()")
            what = r.randrange(8)
            if what < 3:
                lines.append(f"t.append(m[{i}])")
            elif what == 3:
                lines.append(f"m[{i}] = a * 0.25")
            elif what == 4:
                lines += [f"m[{i}], m[{j}] = 1.5, a * 2.0", f"t.append(m[{i}])"]
            elif what == 5:
                lines += [f"x, m[{j}] = a, 7.5", "t.append(x)"]
            elif what == 6:
                lines += ["for k in range(2):", f"    t.append(m[{'k, a' if k == 'pair' else 'k'}])"]
            else:
                lines += [f"m[{i}] = m[{j}] if a > 90 else 3.25", f"t.append([m[{j}] for q in range(2)])"]
        if risky and r.randrange(2):
            lines.append(r.choice(["k = (a, 1) if a % 2 else a", "k = a"]) if ks == ["one", "pair"] else "k = 1")
            lines.append("t.append(m[k])" if ks == ["one", "pair"] else "t.append(k)")
            if r.randrange(3) == 0:
                lines.append(f"t.append(m.__getitem__({'(1, 2)' if 'pair' in ks else '1'}))" if r.randrange(8) == 0 else "t.append(len([m, a, 'x']))")
            if r.randrange(3) == 0 and "one" in ks:
                lines.append("t.append([z for z, _ in zip(m, range(3))])")
        out += [f"def f{f}(m, a):", *indent([*lines, "return t"]), "", ""]
        calls += [f"show(f{f}, C{d}({r.randrange(5)}), {r.choice([1, 2, 5, 10, 11])})" for d in own]
    out += ["def show(f, m, a):", "    try:", "        r = f(m, a)", "        print([[shown(y) for y in x] if isinstance(x, list) else shown(x) for x in r])",
            "    except Exception as e:", "        print(type(e).__name__, e, [t.name for t in traceback.extract_tb(e.__traceback__)][1:])", "", ""]
    if r.randrange(2):   # (called with nothing between: the types stay)
        calls = [c.replace("show(", "print(", 1).replace(", ", "(", 1) + ")" if r.randrange(4) and ", 11)" not in c else c for c in calls]
    r.shuffle(calls)
    top, more = extra(r)
    out[4:4] = top + [""] * 2 * bool(top)
    return "\n".join([*out, *calls, *(f"print(round(C{c}(1).total(), 3))" for c in range(n) if base[c] is None and "total" in "".join(out)), "", "", *more, ""])


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--seeds", default="0:200")
    ap.add_argument("--cpp", action="store_true")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    ap.add_argument("--keep", type=Path, help="write the programs that differ there")
    a = ap.parse_args()
    exe = str(a.snakehead.resolve())
    first, last = (int(x) for x in a.seeds.split(":"))

    with tempfile.TemporaryDirectory() as tmp:
        def one(seed: int) -> tuple[str, bool]:
            d = Path(tmp) / str(seed)
            d.mkdir()
            file = d / f"p{seed}.py"
            file.write_text(program(seed), encoding="utf-8")

            def run(*cmd: str, **env: str) -> subprocess.CompletedProcess[str]:
                return subprocess.run(cmd, cwd=d, capture_output=True, text=True, timeout=300, env={**os.environ, **env})
            want = run(sys.executable, file.name)
            if want.returncode != 0:
                return "", True   # (it raises: a method of one class with another's field)
            told = run(exe, "check", "-X", "no-ast-compare", file.name, SNAKEHEAD_DYNAMIC_WHY="1").stderr
            apart = "apart: " in told and "apart: given up" not in told
            for way in [["run"], *([["run", "--native"]] if a.cpp else [])]:
                got = run(exe, *way, file.name)
                if "error:" in got.stderr and got.stdout == "":
                    old = run(exe, *way, file.name, SNAKEHEAD_APART="0")
                    return ("" if "error:" in old.stderr else f"{way[-1]}: refused, and not without Apart: {got.stderr[:400]}"), False
                if got.stdout != want.stdout:
                    return f"{way[-1]}{' (apart)' if apart else ''}:\n{got.stdout[-600:]}{got.stderr[-400:]}\nCPython:\n{want.stdout[-600:]}", apart
            return "", apart

        failed = parted = 0
        seeds = range(first, last)
        with ThreadPoolExecutor(a.j) as pool:
            for seed, (wrong, apart) in zip(seeds, pool.map(one, seeds)):
                parted += apart
                if wrong:
                    failed += 1
                    print(f"FAIL {seed}: {wrong}")
                    if a.keep:
                        a.keep.mkdir(parents=True, exist_ok=True)
                        (a.keep / f"p{seed}.py").write_text(program(seed), encoding="utf-8")
    if parted * 5 < len(seeds):
        failed += 1
        print(f"FAIL only {parted} of {len(seeds)} programs have something apart")
    print(f"{len(seeds)} programs, {parted} with something apart: {failed} wrong")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
