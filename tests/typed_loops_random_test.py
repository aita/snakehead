# SPDX-License-Identifier: MIT
"""Random loops of dynamic code that the compiler may write twice (semantic/typed_loops.ml), against CPython.

    python tests/typed_loops_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

Each program has functions of one loop over names of several types, called with ints, floats, bools, None, large ints, bytes,
bytearrays and lists. The loops store into what they read, call what makes a bytearray shorter, leave by each way out, share names with
closures, stand in a `with` that swallows exceptions or in a loop with the same target, and what follows them reads or deletes by their names.
SNAKEHEAD_TYPED_LOOPS=all has every loop written twice that can be, and its copy for ints within a bound (opt/bounds.ml). The register VM runs each; with --cpp the C++ path too.
"""

from __future__ import annotations

import argparse
import os
import random
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = (
    ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
)

HEAD = """# snakehead: mode=python
from contextlib import suppress
from enum import IntEnum


class E(IntEnum):
    ONE = 1
    NINE = 9


TEXTS = True


def change(buf):
    if len(buf) > 6:
        buf.pop()


def big(x):
    if type(x) is int and x.bit_length() > 4000:
        return x.bit_length()
    if type(x) in (list, tuple):
        return [big(y) for y in x]
    return x


def run(k, f, data, buf, *args):
    try:
        print(k, big(f(data, buf, *args)), list(buf))
    except Exception as e:
        print(k, type(e).__name__, e if TEXTS else "", list(buf))
"""

NAMES = ["a", "b", "c", "d", "boolop"]   # (the last: what the compiler calls a temporary of `or`, too)
VALUES = [
    "0",
    "1",
    "3",
    "7",
    "-5",
    "300",
    "2**40",
    "2**63 - 1",
    "2**24 + 1",
    "2**30",
    "-(2**47) - 1",
    "2**58",
    "2.5",
    "0.0",
    "True",
    "None",
    "'s'",
    "11",
    "4",
    "2",
]
MEMBERS = ["E.ONE", "E.NINE"]
DATA = [
    "b'\\x01\\x02\\xff\\x40\\x05\\x06\\x07'",
    "b'hello wide'",
    "bytearray(b'\\x09\\x08\\x07\\xf0')",
    "[1, 2, 3, 4, 5, 6]",
    "[1.5, 2, 3]",
]
BUFFERS = [
    "bytearray(8)",
    "bytearray(b'\\x10\\x20\\x30\\x40\\x50')",
    "[7, 7, 7, 7, 7, 7]",
]


class Function:
    """One function with a loop: its lines, and the names bound before the loop and in it"""

    def __init__(self, r: random.Random, number: int) -> None:
        self.r = r
        self.lines: list[str] = []
        self.closure = r.random() < 0.25
        self.params = r.sample(NAMES, r.randint(1, 4))
        self.number = number

    def atom(self, known: list[str]) -> str:
        p = self.r.random()
        if p < 0.68:
            return self.r.choice(known)
        if p < 0.97:
            return str(self.r.choice([0, 1, 2, 3, 5, 7, 255, 1000]))
        return self.r.choice(["0.5", "2.0", "True", "1e3"])

    def index(self, known: list[str]) -> str:
        x = self.r.choice(known)
        return self.r.choice(
            ["i", "i", "i", "i - 1", "(i + 1) % 5", "-i - 1", "i & 3", x, x + " % 7"]
        )

    def expr(self, known: list[str], depth: int) -> str:
        r = self.r
        p = r.random()
        if depth == 0 or p < 0.15:
            return self.atom(known)
        if p < 0.27:
            return f"data[{self.index(known)}]"
        if p < 0.31:
            return f"buf[{self.index(known)}]"
        if p < 0.34:
            return f"-{self.atom(known)}"
        if p < 0.37:
            return f"abs({self.expr(known, depth - 1)})"
        if p < 0.40:
            return f"min({self.expr(known, depth - 1)}, {self.expr(known, depth - 1)})"
        if p < 0.43:
            return f"({self.expr(known, depth - 1)} if {self.test(known)} else {self.expr(known, depth - 1)})"
        if p < 0.45:
            return f"int({self.expr(known, depth - 1)})"
        if p < 0.48:
            return f"({self.expr(known, depth - 1)} {r.choice(['or', 'and'])} {self.expr(known, depth - 1)})"
        op = r.choice(
            ["+", "-", "*", "+", "-", "*", "&", "^", ">>", "//", "%"]
            + (["/"] if r.random() < 0.2 else [])
        )
        left, right = self.expr(known, depth - 1), self.expr(known, depth - 1)
        if op == ">>":
            right = r.choice(["1", "3", "8"])
        if op in ("&", "^", ">>") and any(
            x in left + right for x in (".", "1e", " / ")
        ):
            op = "+"  # (an operation on a float literal that the compiler refuses)
        return f"({left} {op} {right})"

    def test(self, known: list[str]) -> str:
        r = self.r
        if r.random() < 0.05:
            return r.choice(known)
        text = f"{self.expr(known, 1)} {r.choice(['<', '>', '==', '!=', '<=', '>='])} {self.expr(known, 1)}"
        if r.random() < 0.15:
            text += f" {r.choice(['and', 'or'])} {self.expr(known, 1)} < {self.expr(known, 1)}"
        return text

    def statements(
        self, ind: str, known: list[str], many: int, inner: bool, leave: list[str]
    ) -> None:
        r, add = self.r, self.lines.append
        for _ in range(many):
            p = r.random()
            others = [x for x in known if x != "i"]
            if p < 0.45:
                target = r.choice([*NAMES, "t"])
                add(f"{ind}{target} = {self.expr(known, 2)}")
                if target not in known:
                    known.append(target)
            elif p < 0.62:
                add(
                    f"{ind}{r.choice(others or known)} {r.choice(['+=', '-=', '*=', '%='])} {self.expr(known, 1)}"
                )
            elif p < 0.68:
                add(
                    f"{ind}{r.choice(others or known)} {r.choice(['&=', '^='])} {r.choice(known)}"
                )
            elif p < 0.76:
                add(
                    f"{ind}buf[{self.index(known)}] = {self.expr(known, 1)}{r.choice(['', ' % 256', ' % 256'])}"
                )
            elif p < 0.79 and len(others) > 1:
                x, y = r.sample(others, 2)
                add(f"{ind}{x}, {y} = {y}, {x}")
            elif p < 0.82:
                add(f"{ind}change(buf)")
            elif p < 0.835 and self.closure:
                add(f"{ind}{r.choice(['up', 'peek'])}()")
            elif p < 0.95 and not inner:
                add(f"{ind}if {self.test(known)}:")
                self.statements(
                    ind + "    ",
                    list(known) if r.random() < 0.5 else known,
                    r.randint(1, 2),
                    True,
                    leave,
                )
                if r.random() < 0.4:
                    add(f"{ind}else:")
                    self.statements(ind + "    ", list(known), 1, True, leave)
            else:
                add(f"{ind}if {self.test(known)}:")
                add(
                    f"{ind}    "
                    + r.choice([*leave, f"return ('r', {', '.join(known)})"])
                )

    def text(self) -> list[str]:
        r, add = self.r, self.lines.append
        ind = "    "
        known = [*self.params, "i"]
        for x in NAMES:
            if x not in self.params and r.random() < 0.5:
                add(f"{ind}{x} = {r.choice(['0', '1', '0.0', 'n', 'False', 'None'])}")
                known.append(x)
        before = list(known)
        if self.closure:
            shared = r.choice([x for x in known if x != "i"])
            self.lines += [
                f"{ind}def up():",
                f"{ind}    def deep():",
                f"{ind}        nonlocal {shared}",
            ]
            self.lines += [
                f"{ind}        {shared} = {r.choice(['3', '77', '0.5'])}",
                "",
                f"{ind}    deep()",
                "",
            ]
            self.lines += [
                f"{ind}def peek():",
                f"{ind}    return [lambda: {shared}][0]()",
                "",
            ]
        if r.random() < 0.2:
            add(f"{ind}with suppress(ZeroDivisionError, TypeError, IndexError):")
            ind += "    "
        again = ""
        if r.random() < 0.15:
            again = ind + "    "
            add(f"{ind}for i in [5, 6]:")
            ind = again
        if r.random() < 0.3:
            add(f"{ind}for q in range(3):")
            ind += "    "
        by_while = r.random() < 0.5
        if by_while:
            # (a condition that changes what it reads is asked once a round, whichever copy asks it)
            more = " and len(buf) > 2 and buf.pop() >= 0" if r.random() < 0.2 else ""
            self.lines += [f"{ind}i = 0", f"{ind}while i < n{more}:"]
        else:
            add(
                f"{ind}for i in range({r.choice(['n', '1, n', 'n - 1', 'n, 0, -1', '0, n, 2'])}):"
            )
        self.statements(
            ind + "    ",
            known,
            r.randint(2, 6),
            False,
            ["break", "break"] + ([] if by_while else ["continue"]),
        )
        if by_while:
            add(f"{ind}    i += 1")
        if r.random() < 0.3:
            self.lines += [
                f"{ind}else:",
                f"{ind}    {r.choice(NAMES)} = {self.expr(before, 1)}",
            ]
        if again:
            add(f"{again}buf.append(i)")
        if self.closure:
            add("    peek()")
        if r.random() < 0.15:
            add(f"    del buf[{r.choice([*before, 'i'])}]")
        # what each name is after the loop, or that it has no value
        body = "\n".join(self.lines)
        bound = [
            x
            for x in [*NAMES, "t", "i"]
            if x in self.params
            or re.search(rf"(?m)^ *(\w, )?{x}(, \w)? = |^ *for {x} in", body)
        ]
        # (often of some names alone: a name that nothing reads after the loop is the loop's own, whichever copy ends it)
        if r.random() < 0.5:
            bound = [x for x in bound if r.random() < 0.3]
        add("    r = []")
        for x in bound:
            self.lines += [
                "    try:",
                f"        r.append({x})",
                "    except UnboundLocalError as e:",
                "        r.append(str(e))",
            ]
        return [
            "",
            "",
            f"def f{self.number}(data, buf, n, {', '.join(self.params)}):",
            *self.lines,
            "    return r",
        ]


def program(seed: int, functions: int = 40, calls: int = 9) -> str:
    r = random.Random(seed)
    # with members of an Enum among the values the texts of errors are not compared: stdlib/_enum.py computes with a member's value, and
    # an error names int
    enums = seed % 2 == 0
    some = VALUES + MEMBERS * 2 if enums else VALUES
    out = [
        HEAD.rstrip("\n").replace("TEXTS = True", "TEXTS = False")
        if enums
        else HEAD.rstrip("\n")
    ]
    main: list[str] = []
    for k in range(functions):
        f = Function(r, k)
        out += f.text()
        for _ in range(calls):
            values = [
                r.choice(some) if r.random() < 0.5 else r.choice(["1", "2", "9", "17"])
                for _ in f.params
            ]
            n = r.choice(["0", "1", "4", "5", "6", "6", "True", "4.0"])
            main.append(
                f"    run({k}, f{k}, {r.choice(DATA)}, {r.choice(BUFFERS)}, {n}, {', '.join(values)})"
            )
    return "\n".join([*out, "", "", "def main():", *main, "", "", "main()", ""])


def check(seed: int, where: Path, cpp: bool) -> tuple[str, str]:
    """(same, skipped or FAIL, why)"""
    source = where / f"loops{seed}.py"
    source.write_text(program(seed), encoding="utf-8")
    try:
        want = subprocess.run(
            [sys.executable, str(source)],
            check=False,
            capture_output=True,
            text=True,
            timeout=10,
        )
    except subprocess.TimeoutExpired:
        return "skipped", "CPython takes too long"  # (numbers that grow without end)
    if want.returncode != 0 or "MemoryError" in want.stdout:
        return "skipped", want.stderr[-300:]
    env = {**os.environ, "SNAKEHEAD_TYPED_LOOPS": "all"}
    commands = [["run", str(source), "--build-dir", str(where / f"vm{seed}")]]
    if cpp:
        commands.append(["run", "--native", str(source), "--build-dir", str(where / f"out{seed}")])
    for command in commands:
        got = subprocess.run(
            [str(SNAKEHEAD), *command],
            check=False,
            capture_output=True,
            text=True,
            env=env,
            timeout=600,
        )
        if got.stdout != want.stdout:
            pairs = zip(want.stdout.splitlines(), got.stdout.splitlines(), strict=False)
            first = next(
                (f"want {a}\n  got  {b}" for a, b in pairs if a != b), got.stderr[-600:]
            )
            return "FAIL", f"{" ".join(command[:2]) if command[1] == "--native" else "run"}: {first}"
    return "same", ""


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--seeds", default="0:40")
    parser.add_argument("--cpp", action="store_true")
    parser.add_argument("--keep", type=Path)
    args = parser.parse_args()
    first, last = (int(x) for x in args.seeds.split(":"))
    counts = {"same": 0, "skipped": 0, "FAIL": 0}
    with tempfile.TemporaryDirectory() as tmp:
        where = args.keep or Path(tmp)
        where.mkdir(parents=True, exist_ok=True)
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            for seed, (result, why) in zip(
                range(first, last),
                pool.map(lambda s: check(s, where, args.cpp), range(first, last)),
                strict=True,
            ):
                counts[result] += 1
                if result == "FAIL":
                    print(f"FAIL seed {seed}: {why}")
    print(", ".join(f"{n} {what}" for what, n in counts.items()))
    return 1 if counts["FAIL"] or not counts["same"] else 0


if __name__ == "__main__":
    sys.exit(main())
