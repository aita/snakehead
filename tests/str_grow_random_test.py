# SPDX-License-Identifier: MIT
"""Random functions whose str locals grow in loops (`s += t`, `s = s + a + b`), against CPython: on the VM interpreted and by its
JIT (compiler/ocaml/src/vm/inline.ml, "strs that grow"), and compiled to C++ (compiler/ocaml/src/lower/eager.ml).

    python tests/str_grow_random_test.py [--seeds A:B] [--functions N] [--cpp N] [--jobs N] [--shvm SHVM] [--keep DIR]

A str that is longer in place must never be seen to be so by another who holds it: so each function keeps its strs in lists, dicts, other
locals, tuples, closures' arguments and results, looks at them in every way, raises in the middle of a statement and goes on in a handler.
The first N seeds of --cpp are compiled to C++ too.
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
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"

HEAD = '''class Box:
    def __init__(self, held: str) -> None:
        self.held = held

    def add(self, x: str) -> str:
        self.held += x
        if len(self.held) > 500:
            self.held = x[:5]
        return self.held


def same(x: str) -> str:
    return x


def ends(x: str, n: int) -> str:
    y = x
    for i in range(n):
        y += "e"
    return y + x


def odd(x: str, n: int) -> str:
    if n % 3 == 1:
        raise ValueError("odd " + x[-4:])
    return x[:5]


def sum_of(x: str) -> int:
    n = 0
    for c in x:
        n = (n * 31 + ord(c)) % 1000003
    return n


'''
NAMES = ["s", "t", "u"]
TEXTS = ['""', '"a"', '"bc"', '"é"', '"日本"', '"😀"', '"0123456789"', '"-" * 40', '"é" * 90']


class Maker:
    def __init__(self, r: random.Random) -> None:
        self.r = r
        self.out: list[str] = []
        self.loops = 0

    def text(self, deep: int = 2) -> str:
        r = self.r
        v = r.choice(NAMES)
        k = r.randrange(20 if deep > 0 else 8)
        if k < 3:
            return v
        if k < 6:
            return r.choice(TEXTS)
        if k == 6:
            return "str(i)"
        if k == 7:
            return f"{v}[{r.choice(['0:3', '-3:', '1:', ':', 'i:i + 2'])}]"
        a, b = self.text(deep - 1), self.text(deep - 1)
        return [f"same({a})", f"ends({v}, i % 4)", f"odd({a}, i)", f"{v}[i]", f'f"{{{v}}}|{{i}}"', f"({a} + {b})", f"({a} if {self.test()} else {b})",
                f"{v}.replace('a', 'xy')", f"box.add({v}[:2])", f"{v}.removeprefix('q')", f"(pair({v}, i)[0])", f"{v}.rjust(3)"][r.randrange(12)]

    def test(self) -> str:
        r = self.r
        v = r.choice(NAMES)
        w = r.choice(NAMES)
        return r.choice([f"{v} == {w}", f"{v} < {w}", f"len({v}) > {r.randrange(60)}", f"{v}.endswith({w}[-1:])", f"{w}[:2] in {v}", f"i % 3 == {r.randrange(3)}",
                         f"{v}.find('b') > 2", f"{v}.startswith('a')", f"sum_of({v}) % 2 == 0", f"not {v}", f"{v} in seen"])

    def statement(self, pad: str, deep: int) -> None:
        r = self.r
        v = r.choice(NAMES)
        w = r.choice(NAMES)
        k = r.randrange(26)
        put = self.out.append
        if k < 6:
            put(f"{pad}{v} += {self.text()}")
        elif k < 10:
            put(f"{pad}{v} = {v} + {' + '.join(self.text(1) for _ in range(r.randrange(1, 4)))}")
        elif k == 10:
            put(f"{pad}{v} = {self.text()}")
        elif k == 11:
            put(f"{pad}held.append({v})")
        elif k == 12:
            put(f"{pad}seen[{v}] = {w}")
        elif k == 13:
            put(f"{pad}box.held = {v}")
        elif k == 14:
            put(f"{pad}{v}, {w if w != v else 'other'} = {w}, {v}")
        elif k == 15:
            put(f"{pad}n += {r.choice([f'len({v})', f'sum_of({v})', f'{v}.count({w}[:1])', f'len(seen.get({v}, {w}))', f'hash({v}) - hash({v})'])}")
        elif k == 16:
            put(f"{pad}print({v}[-6:], len({v}), {w}[:4], sum_of({w}))")
        elif k == 17:
            put(f"{pad}other = {v}")
        elif k == 18:
            put(f"{pad}pairs.append(({v}, {w}))")
        elif k == 19 and deep > 0:
            put(f"{pad}try:")
            self.block(pad + "    ", deep - 1)
            put(f"{pad}except (ValueError, IndexError) as e:")
            put(f"{pad}    held.append(str(e))")
            put(f"{pad}    held.append({v})")
            if r.random() < 0.5:
                self.block(pad + "    ", deep - 1)
        elif k < 23 and deep > 0:
            put(f"{pad}if {self.test()}:")
            self.block(pad + "    ", deep - 1)
            if r.random() < 0.5:
                put(f"{pad}else:")
                self.block(pad + "    ", deep - 1)
        elif k == 23 and deep > 0 and self.loops < 2:
            self.loops += 1
            put(f"{pad}for j in range({r.randrange(2, 6)}):")
            self.block(pad + "    ", deep - 1)
            self.loops -= 1
        elif k == 24:
            put(f"{pad}if len({v}) > 200:")
            put(f"{pad}    {r.choice(['break', f'return {v}, held'])}" if self.loops else f"{pad}    {v} = {w}[:3]")
        else:
            put(f"{pad}{v} += {r.choice(NAMES)}[-2:]")

    def block(self, pad: str, deep: int) -> None:
        for _ in range(self.r.randrange(1, 4)):
            self.statement(pad, deep)
        self.limit(pad)

    def limit(self, pad: str) -> None:
        self.out.append(f"{pad}if len(s) + len(t) + len(u) > 900:")
        self.out.append(f"{pad}    s, t, u = s[:7], t[-7:], u[3:9]")

    def function(self, n: int) -> None:
        r = self.r
        put = self.out.append
        put(f"def f{n}(s: str, times: int, box: Box) -> tuple[str, list[str]]:")
        put(f"    t = {r.choice(['s', *TEXTS])}")
        put(f"    u = {r.choice(['s', 't', *TEXTS])}")
        put('    other = ""')
        put("    n = 0")
        put("    held: list[str] = []")
        put("    seen: dict[str, str] = {}")
        put("    pairs: list[tuple[str, str]] = []")
        put("    for i in range(times):")
        self.loops = 1
        for _ in range(r.randrange(2, 7)):
            self.statement("        ", 2)
        self.limit("        ")
        self.loops = 0
        put('    shown = [str(sum_of(x)) + ":" + str(len(x)) for x in held + list(seen) + list(seen.values()) + [s, t, u, other, box.held]]')
        put("    shown += [str(sum_of(a)) + str(sum_of(b)) for a, b in pairs]")
        put('    print(n, len(held), sum_of(" ".join(shown)))')
        put(f"    return {r.choice(NAMES)}, held")
        put("")
        put("")


def program(seed: int, functions: int) -> str:
    m = Maker(random.Random(seed))
    for n in range(functions):
        m.function(n)
    m.out += ["def run(k: int, s: str, times: int) -> tuple[str, list[str]]:", "    box = Box(s)"]
    m.out += [f"    if k == {n}:\n        return f{n}(s, times, box)" for n in range(functions)]
    m.out += ['    return "", []', "", "", f"for k in range({functions}):", '    for s in ["", "abc", "é日"]:', "        for times in [1, 4, 60]:", "            try:",
              "                last, held = run(k, s, times)", "                print(k, len(last), last[-5:], sum_of(last), len(held))", "            except (ValueError, IndexError) as e:",
              "                print(k, type(e).__name__, str(e))"]
    return HEAD + "def pair(x: str, n: int) -> tuple[str, int]:\n    return x, n\n\n\n" + "\n".join(m.out) + "\n"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", default="0:24")
    ap.add_argument("--functions", type=int, default=12)
    ap.add_argument("--cpp", type=int, default=1, help="how many of the seeds are compiled to C++ too")
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--shvm", type=Path, help="(default: built by runtime/vm/build.py)")
    ap.add_argument("--keep", type=Path)
    args = ap.parse_args()
    env = dict(os.environ, PYTHONUTF8="1", NO_COLOR="1")
    shvm = args.shvm
    if shvm is None:
        shvm = Path(subprocess.run([sys.executable, ROOT / "runtime" / "vm" / "build.py"], check=True, stdout=subprocess.PIPE, text=True).stdout.splitlines()[-1])
    env["SNAKEHEAD_SHVM"] = str(shvm)
    first, last = map(int, args.seeds.split(":"))
    keep = args.keep or Path(tempfile.mkdtemp(prefix="str_grow_"))
    keep.mkdir(parents=True, exist_ok=True)

    def one(seed: int) -> str:
        path = keep / f"grow{seed}.py"
        path.write_text(program(seed, args.functions), encoding="utf-8")

        def out(command: list[str | Path], **more: str) -> str:
            p = subprocess.run(command, env={**env, **more}, capture_output=True, encoding="utf-8", errors="replace", timeout=600)
            return p.stdout + (f"exit {p.returncode}\n{p.stderr[-2000:]}" if p.returncode else "")

        want = out([sys.executable, path])
        ways = {"VM": out([SNAKEHEAD, "vm", path, "--run"]), "VM, interpreted": out([SNAKEHEAD, "vm", path, "--run"], SNAKEHEAD_VM_JIT="off"),
                "VM, no function taken in": out([SNAKEHEAD, "vm", path, "--run"], SNAKEHEAD_VM_INLINE="0")}
        if seed - first < args.cpp:
            ways["C++"] = out([SNAKEHEAD, "run", path, "-o", keep / f"build{seed}"])
        for way, got in ways.items():
            if got != want:
                a, b = want.splitlines(), got.splitlines()
                at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
                return f"{path}: {way}: line {at + 1}: {b[at:at + 3]} where CPython has {a[at:at + 3]}"
        return ""

    with ThreadPoolExecutor(args.jobs) as pool:
        wrong = [w for w in pool.map(one, range(first, last)) if w]
    for w in wrong:
        print(w)
    print(f"str_grow_random_test: {last - first - len(wrong)} of {last - first} programs as in CPython")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
