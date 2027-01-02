# SPDX-License-Identifier: MIT
"""The memory a program takes while it makes garbage (docs/memory.md, "Safe points"): a loop, or a
recursion, that makes a value of about 1 MB a step and drops it must collect at its safe points, however
the value is made: an operator, a call, an int's arithmetic. Peak resident memory, each way in a process
of its own.

    python tests/memory_test.py [--snakehead PATH] [--cc clang]

Without a safe point a step, 600 steps take 600 MB. Linux (ru_maxrss).
"""
from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIMIT_MB = 64
# 200 deep, what a mark spread over several steps has not freed yet (a safe point a level; 620 without)
# a walk of 16 million characters past ascii, about 500 MB of strs that none holds (the str itself is 36 MB)
LIMITS = {"recursion": 320, "str_walked": 200}

# name -> (definitions, the statements of a step: i the step, t the total)
WAYS = {
    "list_repeat": ("", "xs = [i] * 131072\nt += len(xs)"),
    "list_display": ("", "xs = [i for _ in range(131072)]\nt += len(xs)"),
    "list_append": ("", "xs = [i]\nfor _ in range(131072):\n    xs.append(i)\nt += len(xs)"),
    "in_a_function": ("def big(i: int) -> list[int]:\n    return [i] * 131072\n", "t += len(big(i))"),
    "in_an_init": ("class Box:\n    def __init__(self, i: int) -> None:\n        self.xs = [i] * 131072\n", "t += len(Box(i).xs)"),
    "in_a_branch": ("", "if i % 2 == 0:\n    xs = [i] * 262144\n    t += len(xs)"),
    "str_operator": ("", "s = TEXT + tail\nt += len(s)"),
    "str_of": ("", "s = TEXT + str(i)\nt += len(s)"),
    "operator_no_call": ("", "xs = [i] * 131072\nt += xs[0] % 2"),
    "list_in_place": ("", "xs = [i]\nxs *= 131072\nt += xs[0] % 2"),
    "value_operator": ("@dataclass(frozen=True)\nclass Vec:\n    xs: list[int]\n\n    def __add__(self, o: Vec) -> Vec:\n"
                       "        return Vec([self.xs[0] + o.xs[0]] * 131072)\n", "v = v + w\nt = v.xs[0]"),
    "big_int": ("", "x = huge + i\nt += tiny(x & 7)"),
    # (int operators on a field: no call at all in the C++)
    "field_in_place": ("class Cell:\n    def __init__(self, v: int) -> None:\n        self.v = v\n", "c.v += 1\nt += 1"),
    "field_counted_and_tested": ("", "c.v -= 1\nif c.v <= 0:\n    t += 1"),
    "field_stored": ("", "c.v = huge - i\nt += 1"),
    "field_negated": ("", "c.v = -c.v\nt += 1"),
    "field_inverted": ("", "c.v = ~c.v\nt += 1"),
    "compared_only": ("", "if huge + i > c.v:\n    t += 1"),
    "tested_in_a_branch": ("", "c.v -= 1\nif c.v <= 0:\n    t += 1\nelif i % 2 == 0:\n    xs = [i] * 131072\n    t += len(xs)"),
    # displays and closures, braces in the C++ (MANY times: each is small)
    "field_list_display": ("class Slots:\n    def __init__(self) -> None:\n        self.xs: list[float] = []\n        self.d: dict[str, float] = {}\n        self.f = 0.5\n        self.cb: Callable[[], float] = lambda: 0.0\n        self.s = \"\"\n", "b.xs = [b.f, b.f, 1.0]"),
    "field_dict_display": ("", 'b.d = {"a": b.f}'),
    "field_closure": ("", "f = b.f\nb.cb = lambda: f"),
    "local_display": ("", "ys = [b.f, 1.0]\nif ys[1] < 0.5:\n    t += 1"),
    # a dict whose keys' __hash__ allocates (its frame is not rooted)
    "loud_key": ("class Loud:\n    def __init__(self, n: int) -> None:\n        self.n = n\n\n    def __hash__(self) -> int:\n        return len(str(self.n)) % 7\n\n    def __eq__(self, o: object) -> bool:\n        return isinstance(o, Loud) and self.n == o.n\n", 'b.s = "x" * (1000000 + i % 3)\nloud[Loud(i % 4)] = i'),
    "heavy_key": ("class Heavy:\n    def __init__(self, n: int) -> None:\n        self.n = n\n\n    def __hash__(self) -> int:\n        return len(TEXT * 65536 + str(self.n)) % 7 + self.n % 16\n\n    def __eq__(self, o: object) -> bool:\n        return isinstance(o, Heavy) and self.n == o.n\n", "heavy[hk] = i"),
    "heavy_key_read": ("", "t += heavy[hk] % 2"),
    # what a raise makes
    "raised_in_a_call": ("def check(n: int) -> int:\n    if n >= 0:\n        raise ValueError(\"x\" * (1000000 + n))\n    return n\n", "try:\n    t += check(i)\nexcept ValueError:\n    t += 1"),
    "raised_here": ("", 'try:\n    raise ValueError("v" * (1000000 + i))\nexcept ValueError:\n    t += 1'),
    "raised_and_caught_in_a_call": ("def caught(n: int) -> int:\n    try:\n        raise ValueError(\"v\" * (1000000 + n))\n    except ValueError:\n        return 1\n", "t += caught(i)"),
    "with_statement": ("class Guard:\n    def __init__(self) -> None:\n        self.n = 0\n\n    def __enter__(self) -> None:\n        self.n += len(\"e\" * (1000000 + self.n % 2))\n\n    def __exit__(self, a: type[BaseException] | None, b: BaseException | None, c: TracebackType | None) -> None:\n        self.n += len(\"x\" * (1000000 + self.n % 2))\n", "with g:\n    t += 1"),
    # operators of every container, directly and in a function that calls nothing (its call allocates)
    "bytes_operator": ("", "u = blob + blob\nt += len(u) % 2"),
    "bytes_repeat": ("", "u = blob * (2 + i % 2)\nt += len(u) % 2"),
    "bytes_in_a_function": ("def twice(x: bytes) -> bytes:\n    return x + x\n", "t += len(twice(blob)) % 2"),
    "bytearray_in_a_function": ("def joined(x: bytearray, y: bytearray) -> bytearray:\n    return x + y\n", "t += len(joined(room, room)) % 2"),
    "bytearray_repeat": ("def repeated(x: bytearray, n: int) -> bytearray:\n    return x * n\n", "t += len(repeated(room, 2)) % 2"),
    "dict_in_a_function": ("def merge(x: dict[int, int], y: dict[int, int]) -> dict[int, int]:\n    return x | y\n", "t += len(merge(table, table)) % 2"),
    "tuple_in_a_function": ("def chained(x: tuple[int, ...], y: tuple[int, ...]) -> tuple[int, ...]:\n    return x + y\n", "t += len(chained(row, row)) % 2"),
    "set_in_a_function": ("def either(x: set[int], y: set[int]) -> set[int]:\n    return x | y\n", "t += len(either(group, group)) % 2"),
    "list_in_a_function": ("def both(x: list[int], y: list[int]) -> list[int]:\n    return x + y\n", "t += len(both(line, line)) % 2"),
    "str_in_a_function": ("def said(x: str) -> str:\n    return x + x\n", "t += len(said(tail)) % 2"),
    "list_grown_in_a_function": ("def grown(n: int) -> int:\n    xs = [n]\n    xs *= 131072\n    return len(xs) % 2\n", "t += grown(i)"),
    # garbage of a key function, while the sort or the min that calls it runs
    "sorted_key": ("def heavy_key_of(v: int) -> str:\n    return \"k\" * (1000000 + v % 3)\n", "if i == 0:\n    t += len(sorted([k for k in range(600)], key=lambda v: len(heavy_key_of(v))))"),
    "sort_key": ("", "if i == 0:\n    vs = [k for k in range(600)]\n    vs.sort(key=lambda v: len(heavy_key_of(v)))\n    t += len(vs)"),
    "min_key": ("", "if i == 0:\n    t += min([k for k in range(600)], key=lambda v: len(heavy_key_of(v)))"),
    "max_key": ("", "t += max(i, 1, key=lambda v: len(heavy_key_of(v))) % 2"),
    # a runtime function whose int may be a big one (MANY times)
    "int_of_a_float": ("def whole(x: float) -> int:\n    return math.floor(x)\n", "t += whole(1e300) & 1"),
    "big_int_function": ("def plus(a: int, b: int) -> int:\n    return a + b\n", "t += plus(huge, i) & 7"),
    # a constant past the small ints is made by the compiler, not each time
    "big_constant": ("def top(n: int) -> int:\n    return 9223372036854775807 if n % 2 == 0 else 2 ** 100\n", "c.v = 9223372036854775806\nt += top(i) & 1"),
    # a machine integer past the small ints, stored as an int; a loop over a range past them, whose step makes them
    "machine_integer_stored": ("class Held:\n    def __init__(self) -> None:\n        self.n = 0\n\n\ndef hold(h: Held, n: int) -> None:\n    top = 2 ** 62\n    for i in range(n):\n        if i == 5:\n            top = 2 ** 62 + 3\n        h.n = top\n", "if i == 0:\n    hold(Held(), 3000000)"),
    "range_past_the_small": ("def count(a: int, b: int) -> int:\n    t = 0\n    for i in range(a, b):\n        if i == 7:\n            t = 1\n    return t\n", "if i == 0:\n    t += count(2 ** 62, 2 ** 62 + 3000000)"),
    # a character past ASCII, read from a str: a new one each time, small (MANY times)
    "character_read": ("", "k = wide[i % 5]\nt += len(k)"),
    "character_compared": ("", "if wide[i % 5] < \"b\":\n    t += 1"),
    "character_in_a_function": ("def at(x: str, n: int) -> str:\n    return x[n]\n", "t += len(at(wide, i % 5))"),
    # (what it makes on the way down is garbage at once)
    "recursion": ("def plus_one(a: int) -> int:\n    return a + 1\n\n\ndef down(n: int, a: int) -> int:\n    if n == 0:\n        return 0\n    c = plus_one(a) & 7\n    return down(n - 1, a) + c\n",
                  "if i % 200 == 0:\n    t += down(200, huge)"),
    # for c in s past ascii, whose body makes nothing: the walk's own strs are collected (once, MANY)
    "str_walked": ("", 'last = ""\nfor c in walked:\n    last = c\nt += len(last)'),
}


MANY = {"str_walked": 1, "character_read": 8000000, "character_compared": 8000000, "character_in_a_function": 8000000,
        "int_of_a_float": 2000000, "big_constant": 3000000, "field_list_display": 2000000, "field_dict_display": 1000000, "field_closure": 3000000, "local_display": 3000000}
# what a step uses that is made before the loop
MADE = {"b.": "b = Slots()", "loud[": "loud: dict[Loud, int] = {}", "heavy[": "heavy: dict[Heavy, int] = {Heavy(5): 1}\n    hk = Heavy(5)", "with g:": "g = Guard()",
        "walked": "walked = \"\u00e9\" * 16000000", "blob": "blob = b\"b\" * 500000", "room": "room = bytearray(500000)", "table": "table = {k: k for k in range(5000)}", "row": "row = tuple([k for k in range(65536)])",
        "group": "group = {k for k in range(8000)}", "line": "line = [k for k in range(65536)]", "wide": "wide = \"\u65e5\u672c\u8a9e\u00e9a\""}


# a loop below a call made on a value of no known type (`# snakehead: mode=python`): each callee runs
# work(), whose steps make a list of three each
DYNAMIC_STEPS = 1500000
DYNAMIC = {
    "method": "a.run(n)",
    "method_by_keyword": "a.run(n=n)",
    "method_default": "a.maybe()",
    "method_star_args": "a.many(n, 1, 2)",
    "method_spread": "a.many(*[n, 1, 2], **{'k': 3})",
    "function_value": "held['f'](n)",
    "function_in_a_field": "a.f(n)",
    "bound_method_value": "held['m'](n)",
    "callable_object": "a(n)",
}
DYNAMIC_PROGRAM = f"""# snakehead: mode=python
import sys


def work(n):
    t = 0
    for i in range(n):
        xs = [i, i + 1, i + 2]
        t = t + len(xs)
    return t


class App:
    def __init__(self):
        self.f = lambda n: work(n)

    def run(self, n):
        return work(n)

    def maybe(self, n={DYNAMIC_STEPS}):
        return work(n)

    def many(self, *args, **kw):
        return work(args[0]) + len(args) + len(kw)

    def __call__(self, n):
        return work(n)


def pick(a):
    return a


def main():
    way = sys.argv[1]
    n = {DYNAMIC_STEPS}
    a = pick(App())
    held = {{"f": lambda n: work(n), "m": a.run}}
""" + "".join(f"""    if way == "{name}":
        print({call})
""" for name, call in DYNAMIC.items()) + "\n\nmain()\n"


def program() -> str:
    out = ["from __future__ import annotations", "", "import math", "import sys", "from collections.abc import Callable", "from dataclasses import dataclass", "from types import TracebackType", "from typing import Final", "", 'TEXT: Final = "0123456789abcdef"', "", "", "def tiny(n: int) -> int:", "    return n % 7", "", ""]
    for name, (defs, step) in WAYS.items():
        out += [*defs.splitlines(), "", "", f"def way_{name}(n: int, tail: str, huge: int) -> int:", "    t = 0", *(["    v = Vec([1])", "    w = Vec([1])"] if name == "value_operator" else []), *(["    c = Cell(huge)"] if "c.v" in step else []), *("    " + make for word, make in MADE.items() if word in step.replace("(b.", " b.")), "    for i in range(n):"]
        out += ["        " + line for line in step.splitlines()] + ["    return t", "", ""]
    out += ["def main() -> None:", '    tail = "y" * 1000000', "    huge = 1 << 8000000", "    way = sys.argv[1]"]
    for name in WAYS:
        out += [f'    if way == "{name}":', f"        print(way_{name}({MANY.get(name, 600)}, tail, huge))"]
    return "\n".join([*out, "", "", 'if __name__ == "__main__":', "    main()", ""])


def peak_mb(cmd: list[str]) -> tuple[str, int]:
    """The output, and the peak resident memory (a small Python's only child's)."""
    wrap = ("import resource, subprocess, sys; r = subprocess.run(sys.argv[1:], capture_output=True, text=True); "
            "print(r.stdout.strip() if r.returncode == 0 else f'exit status {r.returncode}', resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss)")
    out, kb = subprocess.run([sys.executable, "-c", wrap, *cmd], capture_output=True, text=True, check=True).stdout.rsplit(maxsplit=1)
    return out, int(kb) // 1024


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--cc", default="clang")
    args = ap.parse_args()
    bad = 0
    with tempfile.TemporaryDirectory() as tmp:
        for stem, text, ways in (("ways", program(), WAYS), ("dynamic_ways", DYNAMIC_PROGRAM, DYNAMIC)):
            src = Path(tmp) / f"{stem}.py"
            src.write_text(text, encoding="utf-8")
            r = subprocess.run([str(args.snakehead), "build", str(src), "--cc", args.cc, "--release", '--config=profile.release.debug="none"', "-X", f"runtime={str(ROOT / "runtime")}",
                                "--build-dir", str(Path(tmp) / "out")], capture_output=True, text=True, cwd=ROOT)
            if r.returncode:
                print((r.stdout + r.stderr)[-3000:])
                return 1
            exe = next((Path(tmp) / "out").glob(f"*/{stem}.exe"))
            for name in ways:
                want = subprocess.run([sys.executable, str(src), name], capture_output=True, text=True, check=True).stdout.strip()
                got, mb = peak_mb([str(exe), name])
                limit = LIMITS.get(name, LIMIT_MB)
                if got != want or mb > limit:
                    bad += 1
                    print(f"FAIL {name}: {mb} MB at the peak (at most {limit}), {got!r}, CPython {want!r}")
    total = len(WAYS) + len(DYNAMIC)
    print(f"{total - bad} of {total} ways to make garbage stay under their limits")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
