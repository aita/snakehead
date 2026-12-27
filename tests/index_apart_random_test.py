# SPDX-License-Identifier: MIT
"""Random programs without hints whose classes take an index of two kinds, or use one field for values of two types, against CPython.

    python tests/index_apart_random_test.py [--snakehead PATH] [--seeds A:B] [--cpp] [-j N] [--keep DIR]

Each has a family of two to four classes: `__getitem__` and `__setitem__` that ask isinstance(i, tuple) in one of several forms,
or take one kind alone, or are left out; fields of the same names that one class fills with a list, another with a dict, an
array or a list of arrays. Functions index their objects with tuples, ints and strs, swap, store several at once, go through
them, and now and then with an index or an object that may be of either, by a method's own name, or by way of what is not
followed: there nothing may be put apart (Semantic.Apart). Where a program raises, it prints what and in which functions.
The register VM runs each; with --cpp the C++ too. At least a third must have something apart, or the test says little.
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


def program(seed: int) -> str:
    r = random.Random(seed)
    n = r.randrange(2, 5)
    risky = r.randrange(3) == 0   # (something that nothing may be put apart for)
    out = ["# snakehead: dynamic", "import traceback", "from array import array", "", ""]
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
    return "\n".join([*out, *calls, *(f"print(round(C{c}(1).total(), 3))" for c in range(n) if base[c] is None and "total" in "".join(out)), ""])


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
            told = run(exe, "check", "--no-ast-compare", file.name, SNAKEHEAD_DYNAMIC_WHY="1").stderr
            apart = "apart: " in told and "apart: given up" not in told
            for way in [["vm", "--run"], *([["run"]] if a.cpp else [])]:
                got = run(exe, *way, file.name)
                if "error:" in got.stderr and got.stdout == "":
                    old = run(exe, *way, file.name, SNAKEHEAD_APART="0")
                    return ("" if "error:" in old.stderr else f"{way[0]}: refused, and not without Apart: {got.stderr[:400]}"), False
                if got.stdout != want.stdout:
                    return f"{way[0]}{' (apart)' if apart else ''}:\n{got.stdout[-600:]}{got.stderr[-400:]}\nCPython:\n{want.stdout[-600:]}", apart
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
    if parted * 3 < len(seeds):
        failed += 1
        print(f"FAIL only {parted} of {len(seeds)} programs have something apart")
    print(f"{len(seeds)} programs, {parted} with something apart: {failed} wrong")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
