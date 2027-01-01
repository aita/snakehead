# SPDX-License-Identifier: MIT
"""What relations between values prove (docs/design/relations.md).

    python tests/relations_test.py [--update] [--fuzz N] [--seed S] [-j J] [--snakehead PATH] [--keep]
                                   [--build N]

1. tests/relations/*.py against their *.txt: the indexes that keep their check, with why, then every
   proof with its certificate (`snakehead check --report=bounds --report=relations`); threads.py also as a program
   with threads (`-X host-threads`). What
   makes a program one with threads is tested on its own (`with_threads`).
2. Every answer against CPython. Random programs (`--fuzz N`, 400 without it; --seed;
   half as many again, or `--wraps N`, with ints of 64 bits that wrap, int = "native") are checked
   by the compiler, then run by this Python with each operation the compiler has an answer for
   replaced by one that tests it: an index proven to be inside its container, a divisor proven
   not to be 0, a count not negative, a pop() of a list not empty; and each int expression's and
   local's range (`--report=ranges`). A wrong proof shows as the operation and its values. The files of
   tests/relations and tests/ranges are run the same way. A program of the fuzz that fails is
   kept in build/relations.
3. With --build N, a program of N random functions compiled (clang) with `-X assert-ranges`, which tests each
   answer in the C++ too, and with AddressSanitizer without it, so that a wrong answer reads outside
   its list: both must print what CPython prints.
"""
from __future__ import annotations

import argparse
import ast
import copy
import ctypes
import io
import json
import os
import random
import re
import signal
import subprocess
import sys
import tempfile
import threading
from collections.abc import Callable, Iterable, Iterator
from concurrent.futures import ProcessPoolExecutor
from contextlib import redirect_stdout
from pathlib import Path
from typing import Any

import certificates

try:
    import resource
except ImportError:      # not on Windows: a program that runs away is then not stopped
    resource = None  # type: ignore[assignment]

ROOT = Path(__file__).resolve().parent.parent
MAX_STEPS = 400          # loop passes of one run of a random program


class Stop(BaseException):
    """The run has gone on long enough."""


class Wrong(BaseException):
    """An answer that does not hold."""


# -- the compiler's answers, as text by line ----------------------------------------------

LINE = re.compile(r"line (\d+), in ([^:]*): (.*)")
RANGE = re.compile(r"(.*): (?:\[([^,\]]+), ([^\]]+)\]|none \((at least|at most) ([^)]+)\)); ?.*")


class Answers:
    def __init__(self, exe: Path, file: Path, *options: str) -> None:
        self.goals: dict[int, set[str]] = {}
        self.ranges: dict[tuple[int, str], tuple[int | None, int | None]] = {}
        self.locals: dict[tuple[str, str], tuple[int | None, int | None]] = {}
        proofs = file.with_name(file.stem + f".{os.getpid()}.json")   # (beside a test's own file: one name a process)
        r = subprocess.run([str(exe), "check", "-X", "no-ast-compare", "--report=relations", "-X", f"certificates={proofs}", '--config=lints.cpython-diff="off"',
                            '--config=lints.cpython-may-diff="off"', *options, str(file)], capture_output=True, text=True)
        self.error = r.stderr if r.returncode != 0 else ""
        self.crashed = r.returncode not in (0, 1) or "exception" in r.stderr.lower() and "Fatal" in r.stderr
        for line in r.stdout.splitlines():
            if m := LINE.fullmatch(line):
                self.goals.setdefault(int(m[1]), set()).add(m[3])
        # the proofs as the compiler hands them over, by a checker that shares nothing with it
        self.proofs, self.refused, self.partial = 0, list[str](), list[str]()
        if proofs.exists():
            self.proofs, self.refused, self.partial = certificates.check(proofs)
            listed = {(g["at"][0], g["text"]) for m in json.loads(proofs.read_text(encoding="utf-8"))["modules"] for f in m["functions"] for g in f["goals"] if g["used"]}
            self.refused += [f"no certificate of line {line}: {goal}" for line, goals in self.goals.items() for goal in sorted(goals) if (line, goal) not in listed]
            proofs.unlink()
        r = subprocess.run([str(exe), "check", "-X", "no-ast-compare", "--report=ranges", '--config=lints.cpython-diff="off"', '--config=lints.cpython-may-diff="off"',
                            *options, str(file)], capture_output=True, text=True)
        for line in r.stdout.splitlines():
            m = LINE.fullmatch(line)
            g = m and (RANGE.fullmatch(m[3]) or re.fullmatch(r"(.*?): none; .*", m[3]))
            if not m or not g:
                continue
            lo = hi = None
            if g.re is not RANGE:
                pass
            elif g[2]:
                lo, hi = eval(g[2], {}), eval(g[3], {})
            elif g[4] == "at least":
                lo = eval(g[5], {})
            else:
                hi = eval(g[5], {})
            key = g[1]
            table, k = (self.locals, (m[2], key[6:])) if key.startswith("local ") else (self.ranges, (int(m[1]), key))
            # the same text twice on a line: what holds of both
            if k in table:
                a, b = table[k]  # type: ignore[index]
                lo = None if lo is None or a is None else min(a, lo)
                hi = None if hi is None or b is None else max(b, hi)
            table[k] = (lo, hi)  # type: ignore[index]


# -- the program with its answers tested ---------------------------------------------------

class Test(ast.NodeTransformer):
    """Each operation replaced by a call that tests the answer about it, then does it."""

    def __init__(self, source: str, answers: Answers, wraps: int = 0) -> None:
        self.source, self.answers = source, answers
        self.wraps = wraps      # an int is of so many bits: what an operation gives is wrapped, as --int does (0: of any size)
        self.func = [""]

    def text(self, e: ast.AST) -> str:
        return ast.get_source_segment(self.source, e) or "?"

    def goal(self, line: int, text: str) -> bool:
        return text in self.answers.goals.get(line, ())

    def call(self, f: str, *args: ast.expr) -> ast.expr:
        return ast.Call(ast.Name(f, ast.Load()), list(args), [])

    def index(self, value: ast.expr, index: ast.expr, new: ast.expr) -> ast.expr:
        """The index expression [new], tested against what is proven of value[index]."""
        i, xs, line = self.text(index), self.text(value), index.lineno
        lo = 1 if self.goal(line, f"0 <= {i}") else 2 if self.goal(line, f"-len({xs}) <= {i}") else 0
        hi = 1 if self.goal(line, f"{i} < len({xs})") else 0
        if not (lo or hi):
            return new
        return self.call("_index", new, ast.parse(xs, mode="eval").body, ast.Constant(lo), ast.Constant(hi), ast.Constant(f"line {line}: {xs}[{i}]"))

    def ranged(self, e: ast.expr, new: ast.expr) -> ast.expr:
        r = self.answers.ranges.get((e.lineno, self.text(e)))
        if r is None or r == (None, None):
            return new
        return self.call("_range", new, ast.Constant(r[0]), ast.Constant(r[1]), ast.Constant(f"line {e.lineno}: {self.text(e)}"))

    def visit_FunctionDef(self, node: ast.FunctionDef) -> ast.AST:
        self.func.append(node.name)
        node.body = [s for b in node.body for s in self.stmts(self.visit(b))]
        self.func.pop()
        return node

    def visit_ClassDef(self, node: ast.ClassDef) -> ast.AST:
        name = node.name
        for m in node.body:
            if isinstance(m, ast.FunctionDef):
                self.func.append(f"{name}.{m.name}")
                m.body = [s for b in m.body for s in self.stmts(self.visit(b))]
                self.func.pop()
        return node

    @staticmethod
    def stmts(x: object) -> list[ast.stmt]:
        return x if isinstance(x, list) else [x]  # type: ignore[list-item]

    def after(self, node: ast.stmt, names: list[str]) -> list[ast.stmt]:
        """[node], then its assigned locals tested against their ranges."""
        out: list[ast.stmt] = [node]
        for n in names:
            r = self.answers.locals.get((self.func[-1], n))
            if r and r != (None, None):
                out.append(ast.Expr(self.call("_range", ast.Name(n, ast.Load()), ast.Constant(r[0]), ast.Constant(r[1]),
                                              ast.Constant(f"line {node.lineno}: local {n}"))))
        return out

    @staticmethod
    def names(t: ast.expr) -> list[str]:
        return [n.id for n in ast.walk(t) if isinstance(n, ast.Name) and isinstance(n.ctx, ast.Store)]

    def visit_Assign(self, node: ast.Assign) -> list[ast.stmt]:
        self.generic_visit(node)
        return self.after(node, [n for t in node.targets for n in self.names(t)])

    def visit_AnnAssign(self, node: ast.AnnAssign) -> list[ast.stmt]:
        if node.value is not None:
            node.value = self.visit(node.value)
        return self.after(node, self.names(node.target))

    def visit_AugAssign(self, node: ast.AugAssign) -> list[ast.stmt]:
        value = node.value
        node.target = self.visit(node.target)
        again = copy.deepcopy(node.target)
        node.value = self.operand(node.op, value, self.visit(value))
        out = self.after(node, self.names(node.target))
        if self.wraps:
            read = copy.deepcopy(again)
            read.ctx = ast.Load()  # type: ignore[union-attr]
            out.insert(1, ast.Assign([again], self.call("_wrap", read)))
        return out

    def visit_For(self, node: ast.For) -> ast.stmt:
        head = self.after(ast.Pass(lineno=node.lineno, col_offset=0), self.names(node.target))[1:]
        node.iter = self.visit(node.iter)
        node.body = [ast.Expr(self.call("_tick")), *head, *(s for b in node.body for s in self.stmts(self.visit(b)))]
        return node

    def visit_While(self, node: ast.While) -> ast.stmt:
        node.test = self.visit(node.test)
        node.body = [ast.Expr(self.call("_tick")), *(s for b in node.body for s in self.stmts(self.visit(b)))]
        return node

    def operand(self, op: ast.operator, e: ast.expr, new: ast.expr) -> ast.expr:
        t = self.text(e)
        if isinstance(op, (ast.Div, ast.FloorDiv, ast.Mod)) and self.goal(e.lineno, f"{t} != 0"):
            return self.call("_nonzero", new, ast.Constant(f"line {e.lineno}: {t} != 0"))
        if isinstance(op, (ast.LShift, ast.RShift)) and self.goal(e.lineno, f"0 <= {t}"):
            return self.call("_count", new, ast.Constant(f"line {e.lineno}: 0 <= {t}"))
        return new

    def visit_BinOp(self, node: ast.BinOp) -> ast.expr:
        new: ast.expr = ast.BinOp(self.visit(node.left), node.op, self.operand(node.op, node.right, self.visit(node.right)))
        return self.ranged(node, self.call("_wrap", new) if self.wraps else new)

    def visit_UnaryOp(self, node: ast.UnaryOp) -> ast.expr:
        node.operand = self.visit(node.operand)
        return self.call("_wrap", node) if self.wraps and isinstance(node.op, ast.USub) else node

    def visit_ListComp(self, node: ast.ListComp) -> ast.expr:
        self.generic_visit(node)
        if self.wraps:
            for g in node.generators:
                g.iter = self.call("_few", g.iter)
        return node

    def visit_Name(self, node: ast.Name) -> ast.expr:
        # (the report names only the reads a fact cuts: one read of the name on the line)
        once = len(re.findall(rf"\b{node.id}\b", self.source.splitlines()[node.lineno - 1])) == 1
        return self.ranged(node, node) if isinstance(node.ctx, ast.Load) and once else node

    def visit_Subscript(self, node: ast.Subscript) -> ast.expr:
        if isinstance(node.slice, ast.Slice):
            return self.generic_visit(node)  # type: ignore[return-value]
        new = self.index(node.value, node.slice, self.visit(node.slice))
        return ast.Subscript(self.visit(node.value), new, node.ctx)

    def visit_Call(self, node: ast.Call) -> ast.expr:
        f = node.func
        if isinstance(f, ast.Attribute) and f.attr == "pop" and not node.args and self.goal(f.value.lineno, f"0 < len({self.text(f.value)})"):
            return ast.Call(ast.Attribute(self.call("_filled", self.visit(f.value), ast.Constant(f"line {node.lineno}: {self.text(node)}")), "pop", ast.Load()), [], [])
        node.args = [self.visit(a) for a in node.args]
        node.func = self.visit(f) if isinstance(f, ast.Attribute) else f
        return self.call("_wrap", node) if self.wraps and isinstance(f, ast.Name) and f.id == "abs" else node

    def visit_arg(self, node: ast.arg) -> ast.arg:
        return node


class Run:
    """The tests, and how often each kind was made."""

    def __init__(self) -> None:
        self.steps = 0
        self.made = 0

    def names(self, bits: int = 64) -> dict[str, object]:
        def index(i: int, xs: list[int], lo: int, hi: int, what: str) -> int:
            self.made += 1
            if lo == 1 and i < 0 or lo == 2 and i < -len(xs) or hi and i >= len(xs):
                raise Wrong(f"{what}: the index is {i}, the length {len(xs)}")
            return i

        def range_(v: object, lo: int | None, hi: int | None, what: str) -> object:
            self.made += 1
            if isinstance(v, int) and (lo is not None and v < lo or hi is not None and v > hi):
                raise Wrong(f"{what}: {v} is not in [{lo}, {hi}]")
            return v

        def nonzero(v: float, what: str) -> float:
            self.made += 1
            if v == 0:
                raise Wrong(what)
            return v

        def count(v: int, what: str) -> int:
            self.made += 1
            if v < 0:
                raise Wrong(f"{what}: it is {v}")
            return v

        def filled(xs: list[int], what: str) -> list[int]:
            self.made += 1
            if not xs:
                raise Wrong(what)
            return xs

        def tick() -> None:
            self.steps += 1
            if self.steps > MAX_STEPS:
                raise Stop

        def wrap(v: object) -> object:
            return (v + 2**(bits - 1)) % 2**bits - 2**(bits - 1) if type(v) is int else v

        def few(xs: Iterable[object]) -> Iterator[object]:
            for i, x in enumerate(xs):
                if i > MAX_STEPS:
                    raise Stop
                yield x

        return {"_wrap": wrap, "_few": few, "_index": index, "_range": range_, "_nonzero": nonzero, "_count": count, "_filled": filled, "_tick": tick}


def tested(source: str, answers: Answers, name: str, wraps: int = 0) -> dict[str, object]:
    tree = Test(source, answers, wraps).visit(ast.parse(source))
    env: dict[str, object] = {"__name__": name}
    exec(compile(ast.fix_missing_locations(tree), "<program>", "exec"), env)
    return env


# -- random programs -------------------------------------------------------------------------

PRELUDE = '''\
from collections.abc import Iterator

from snakehead.types import i8, u8


class Box:
    def __init__(self, xs: list[int], n: int) -> None:
        self.xs = xs
        self.n = n

    def step(self) -> None:
        self.n += 1

    def cut(self) -> None:
        if self.xs:
            self.xs.pop()


def grow(p: list[int]) -> None:
    p.append(1)


def shrink(p: list[int]) -> None:
    if len(p) > 0:
        p.pop()


def pure(p: int, q: int) -> int:
    return p - q


def drain(p: list[int]) -> Iterator[int]:
    while p:
        yield p.pop()


'''


class Maker:
    """A random function f over two lists, three ints and a Box: its statements are of the kinds
    relations are about, and each line has at most one operation of a text."""

    INTS = ["i", "j", "k", "a", "b", "c"]
    LISTS = ["xs", "ys", "zs", "ws", "box.xs"]

    def __init__(self, rng: random.Random, built: bool = False, wraps: int = 0) -> None:
        self.r = rng
        self.wraps = wraps      # ints of so many bits: more negations, abs() and numbers beside the ends
        self.built = built      # for a program run as it is: its loops end, its values stay small
        self.out: list[str] = []
        self.budget = rng.randint(8, 26)
        self.loops = 0

    def pick(self, *xs: str) -> str:
        return self.r.choice(xs)

    def var(self) -> str:
        return self.r.choice(self.INTS[:4] if self.r.random() < 0.8 else [*self.INTS, "box.n"])

    def lst(self) -> str:
        return self.r.choices(self.LISTS, [6, 3, 3, 2, 2])[0]

    def term(self) -> str:
        r = self.r.random()
        if r < 0.5:
            return self.var()
        if r < 0.75:
            return f"len({self.lst()})"
        return str(self.r.randint(-2, 4))

    def expr(self) -> str:
        r, t, u = self.r.random(), self.term(), self.term()
        n = self.r.randint(1, 3)
        if self.wraps and self.r.random() < 0.25:
            v, w = self.var(), self.var()
            return self.r.choice([f"-{v}", f"-{v} + {n}", f"abs({v})", f"abs({v}) + {n}", f"abs({v}) - {w}", f"{v} + {w}", f"{v} - {w}", f"{v} * 2", f"{v} // -1", f"{v} * -1",
                                  f"{v} + {2**(self.wraps - 1) - 1 - n}", f"{v} - {2**(self.wraps - 2)}", f"abs(-{v} + {n})", f"-abs({v})", f"-(-{v})"])
        if self.r.random() < 0.05:
            return self.pick("int(w)", "int(s)", "int(w) + 1")
        if self.r.random() < 0.06:
            # bits: operands at a power of two, just past it, and below 0
            edge = lambda: self.r.choice([f"({self.var()} & {self.r.choice([3, 7, 8, 15])})", str(self.r.choice([-8, -1, 0, 1, 3, 4, 7, 8, 9, 255, 256])),
                                          self.var(), f"bs[{self.pick('0', '1', '2')}]", f"({self.var()} % {self.r.choice([4, 8, 9])})"])
            return f"{edge()} {self.pick('|', '^', '^')} {edge()}"
        if self.r.random() < 0.06:
            # a byte, a place, a count: results inside constant bounds
            xs = self.lst()
            return self.pick(f"bs[{self.pick('0', '1', '2', '-1', self.var())}]", "bytearray(bs).pop()", f"{xs}.count({self.var()})", f"{xs}.index({self.var()})",
                             f"'abca'.find('{self.pick('a', 'b', 'q', '')}') + {n}", "'abca'.count('')", "bs.find(9)", f"({self.var()}).bit_length()", f"int({self.var()} > 1)")
        if r < 0.25:
            return t
        if r < 0.45:
            return f"{t} {self.pick('+', '-')} {n}"
        if r < 0.55:
            return f"{t} {self.pick('+', '-')} {u}"
        if r < 0.65:
            return f"({t} + {u}) // 2"
        if r < 0.72:
            return f"{t} % {self.r.choice([str(n), '-3', '(' + u + ')'])}"
        if r < 0.78:
            return f"{t} // {self.r.choice([str(n), '-2', '(' + u + ')'])}"
        if r < 0.84:
            return f"{self.pick('min', 'max')}({t}, {u})"
        if r < 0.87:
            return f"abs({t})"
        if r < 0.90:
            return f"{t} & {self.r.choice([3, 7, 5, -2])}"
        if r < 0.93:
            return f"({t} {self.pick('|', '^', '&')} {u})"
        if r < 0.95:
            return f"{t} {self.pick('>>', '<<')} {n if self.built else self.r.choice([str(n), '29', '60'])}"
        if r < 0.97:
            return f"pure({t}, {u})"
        if self.built or self.r.random() < 0.5:
            return f"{t} * {n}"
        # (constants whose product with a factor passes the 63 bits of the compiler's own ints)
        return self.r.choice([f"{t} * {u}", f"(8 * {t}) * {self.pick('1152921504606846975', '1152921504606846976', '-1152921504606846976', '4611686018427387903')} + {n}"])

    def cond(self, depth: int = 0) -> str:
        r = self.r.random()
        if depth < 2 and r < 0.3:
            return f"{self.cond(depth + 1)} {self.pick('and', 'and', 'or')} {self.cond(depth + 1)}"
        if depth < 2 and r < 0.35:
            return f"not ({self.cond(depth + 1)})"
        if r < 0.45:
            return self.lst()
        if r < 0.6 and self.wraps and self.r.random() < 0.5:
            v, n = self.var(), self.r.randint(1, 4)
            return f"{self.pick('0 <= ', '-1 < ')}{self.pick(f'-{v} + {n}', f'-{v}', f'abs({v})', f'abs({v}) + {n}', f'{v} + {n}', f'{v} - {n}')} < len({self.lst()})"
        if r < 0.6:
            return f"0 <= {self.var()} < len({self.lst()})"
        op = self.r.choices(["<", "<=", ">", ">=", "==", "!="], [6, 4, 3, 3, 1, 2])[0]
        if self.r.random() < 0.08:
            return f"({self.r.choice(['i', 'j', 'k'])} := {self.expr()}) {op} {self.expr()}"
        return f"{self.var()} {op} {self.expr()}"

    def line(self, depth: int, text: str) -> None:
        self.out.append("    " * depth + text)

    def index(self, xs: str) -> str:
        v = self.var()
        if self.wraps and self.r.random() < 0.3:
            return self.r.choice([f"abs({v})", f"-{v}", f"abs({v}) + {self.r.randint(1, 4)}", f"-{v} + {self.r.randint(1, 4)}", f"-(-{v})", f"abs({v}) - 1"])
        return self.r.choice([v, v, v, f"{v} + 1", f"{v} - 1", f"len({xs}) - 1", f"{v} // 2", "0", "-1", f"-{v}", f"len({xs}) - {v}", f"({self.expr()})"])

    def use(self, depth: int) -> None:
        """One operation the compiler has answers for."""
        xs = self.lst()
        i = self.index(xs)
        if self.r.random() < 0.06:
            v, w, k = self.var(), self.var(), self.r.choice([3, 4, 7, 8])
            self.line(depth, f"if {self.pick('0', '0', '-1')} <= {v} <= {k} and 0 <= {w} <= {self.r.choice([3, 4, 7, 8])}:")
            self.line(depth + 1, f"t += tb[{v} {self.pick('|', '^')} {w}]")
            return
        self.line(depth, self.r.choice([
            f"t += {xs}[{i}]", f"t += {xs}[{i}]", f"{xs}[{i}] = t", f"{xs}[{i}] += 1", f"k = {xs}[{i}]",
            f"t += {self.term()} // {self.var()}", f"t = t % {self.var()}", f"t += 5 >> {self.var()}", f"t += {xs}.pop()",
            f"t += {xs}[{i}] if {self.cond(1)} else 0"]))

    def block(self, depth: int) -> None:
        for _ in range(self.r.randint(1, 4)):
            self.stmt(depth)

    def stmt(self, depth: int) -> None:
        self.budget -= 1
        r = self.r.random()
        if self.budget < 0 or depth > 5 or r < 0.2:
            self.use(depth)
        elif r < 0.28:
            self.guarded(depth)
        elif r < 0.31:
            self.rescued(depth)
        elif r < 0.45:
            v = self.r.choice(["i", "j", "k", "i", "j", "k", "a", "box.n"])
            n_ = self.r.choice([1, 3, 100, 200])
            if self.r.random() < 0.08:
                # a fixed width, whose arithmetic wraps
                self.line(depth, self.r.choice([f"w = u8({self.expr()})", f"s = i8({self.expr()})", f"w {self.pick('+=', '-=', '*=', '//=', '%=', '&=')} u8({n_})",
                                                f"s {self.pick('+=', '-=', '*=')} i8({n_})", "w = w + w", "s = -s", "w = w - u8(1)", "s = s + s", "i = int(w)", "j = int(s)"]))
            elif self.r.random() < 0.35:
                self.line(depth, f"{v} {self.pick('+=', '-=', '+=')} {self.r.choice(['1', '1', '2', self.term()])}")
            elif self.r.random() < 0.2 and v != "box.n":
                w = self.r.choice([x for x in ("i", "j", "k") if x != v])
                self.line(depth, f"{v}, {w} = {self.expr()}, {self.expr()}")
            else:
                self.line(depth, f"{v} = {self.expr()}")
        elif r < 0.58:
            self.line(depth, f"if {self.cond()}:")
            self.block(depth + 1)
            if self.r.random() < 0.3:
                self.line(depth, "else:")
                self.block(depth + 1)
        elif r < 0.64 and self.loops > 0:
            self.line(depth, f"if {self.cond()}:")
            if self.r.random() < 0.5:
                self.line(depth + 1, self.r.choice([f"{self.pick('i', 'j', 'k')} = {self.expr()}", f"{self.pick('i', 'j', 'k')} -= {self.r.randint(1, 3)}"]))
            self.line(depth + 1, self.pick("break", "continue", "continue"))
        elif r < 0.66:
            self.line(depth, f"if {self.cond()}:")
            self.line(depth + 1, "return t")
        elif r < 0.68:
            self.line(depth, f"assert {self.cond()}")
        elif r < 0.80 and self.loops < 3:
            self.loop(depth)
        elif r < 0.92:
            self.change(depth)
        elif r < 0.96:
            self.line(depth, "try:")
            self.block(depth + 1)
            kind = self.r.random()
            if kind < 0.7:
                self.line(depth, f"except {self.pick('IndexError', 'ZeroDivisionError', 'Exception')}:")
                self.block(depth + 1)
            if kind > 0.5:
                self.line(depth, "finally:")
                loops, self.loops = self.loops, 0      # no break or continue in a finally
                self.budget -= 3
                self.use(depth + 1)
                self.line(depth + 1, f"{self.pick('i', 'j')} = {self.expr()}")
                self.loops = loops
        else:
            self.use(depth)

    def change(self, depth: int) -> None:
        """A statement that may change a length, a field or an alias."""
        xs, ys = self.lst(), self.lst()
        e = self.expr()
        if self.built:
            self.line(depth, f"if len({xs}) < 40 and len({ys}) < 40:")
            depth += 1
        count = f"min({self.var()}, 30)" if self.built else self.var()
        self.line(depth, self.r.choice([
            f"{xs}.append({e})", f"{xs}.append({e})", f"{xs}.pop()", f"{xs}.clear()", f"{xs}.insert({e}, 1)", f"{xs}.extend({ys})", f"del {xs}[0]",
            f"grow({xs})", f"shrink({xs})", "box.step()", "box.cut()", f"box.xs = {xs}", f"box.n = {e}", "other.n = 9", f"other.xs = {xs}",
            f"zs = [0] * {count}", f"zs = {xs} + {ys}", f"zs = {xs}[1:]", f"zs = {xs}[:{self.var()}]", f"zs = list({xs})", f"ws = {self.pick('xs', 'ys', 'zs')}",
            f"zs = [q + 1 for q in {xs}]", f"zs = [q for q in range({count}) if q > 1]", f"{self.pick('xs', 'ys')} = {xs}", "other = box",
            f"{self.pick('xs', 'zs')} += {ys}", f"{xs}.reverse()", f"{xs}.sort()", f"{xs}[1:2] = {ys}"]))

    def guarded(self, depth: int) -> None:
        """An index whose test comes first, with something between them that may undo it."""
        v, xs = self.var(), self.lst()
        if self.wraps and self.r.random() < 0.6:
            # one form of a value tested, another one, equal to it for some values only, the index
            n, w = self.r.randint(0, 5), self.var()
            forms = [f"-{v}", f"abs({v})", v, f"abs(-{v})", f"-(-{v})", f"{v} // -1", f"{v} * -1", f"-abs({v})", f"{v} - {w}", f"abs({v} - {w})", f"{w} - {v}", f"-({v} - {w})"]
            test, use = (f"{self.r.choice(forms)} {self.pick('+', '+', '-')} {n}" for _ in range(2))
            self.line(depth, self.r.choice([f"if 0 <= {test} < len({xs}):", f"if {test} >= 0 and {test} < len({xs}):", f"if -1 < {test} and len({xs}) > {test}:"]))
            self.line(depth + 1, f"t += {xs}[{use}]")
            return
        self.line(depth, self.r.choice([f"if 0 <= {v} < len({xs}):", f"if 0 <= {v} < len({xs}):", f"if len({xs}) > {v} and {v} >= 0:", f"while 0 <= {v} < len({xs}):"]))
        loop = self.out[-1].lstrip().startswith("while")
        if loop and self.built:
            self.line(depth + 1, "tick()")
        for _ in range(self.r.randint(0, 2)):
            if self.r.random() < 0.75:
                self.change(depth + 1)
            else:
                w = self.r.choice([v, self.var()])
                self.line(depth + 1, f"{w} = {self.expr()}")
        resumed = self.r.random() < 0.15      # each pass takes one from the list
        if resumed:
            self.line(depth + 1, f"for q in drain({self.pick(xs, xs, 'ys', 'ws')}):")
            if self.built:
                self.line(depth + 2, "tick()")
        self.line(depth + 1 + resumed, self.r.choice([f"t += {xs}[{v}]", f"{xs}[{v}] = t", f"{xs}[{v}] += 1"]))
        if loop:
            self.line(depth + 1, f"{v} += 1")

    def rescued(self, depth: int) -> None:
        """An index whose test comes before a try that may undo it, read where the try left off."""
        v, xs = self.var(), self.lst()
        self.line(depth, f"if 0 <= {v} < len({xs}):")
        self.line(depth + 1, "try:")
        if self.r.random() < 0.5:
            self.line(depth + 2, f"{v} {self.pick('+=', '-=')} {self.r.randint(1, 4)}")
        else:
            self.change(depth + 2)
        self.line(depth + 2, f"t += {self.lst()}[{self.expr()}]")
        self.line(depth + 1, self.pick("except IndexError:", "finally:"))
        self.line(depth + 2, f"t += {xs}[{v}]")

    def body(self, depth: int) -> None:
        if self.built:
            self.line(depth, "tick()")
        self.block(depth)

    def loop(self, depth: int) -> None:
        self.loops += 1
        r = self.r.random()
        v = self.pick("i", "j", "k")
        xs = self.lst()
        if r < 0.45:
            self.line(depth, f"while {self.cond()}:")
            self.body(depth + 1)
            if self.r.random() < 0.7:
                self.line(depth + 1, self.r.choice([f"{v} += 1", f"{v} -= 1", f"{v} += 2"]))
        elif r < 0.75:
            stop = self.r.choice([f"len({xs})", f"len({xs})", f"len({xs}) - 1", self.var(), self.expr()])
            self.line(depth, "for " + self.r.choice([
                f"{v} in range({stop})", f"{v} in range({self.term()}, {stop})", f"{v} in range({self.term()}, {stop}, 2)",
                f"{v} in range({stop}, {self.term()}, -1)", f"{v} in range(len({xs}) - 1, -1, -1)", f"{v} in reversed(range({stop}))",
                f"{v} in reversed(range({self.term()}, {stop}, 2))"]) + ":")
            self.body(depth + 1)
            if self.r.random() < 0.3:
                self.line(depth + 1, f"{v} = {self.expr()}")
            if self.r.random() < 0.4:
                self.line(depth, f"t += {xs}[{v}]")      # what the loop left in it
        elif r < 0.9:
            self.line(depth, f"for {v}, {self.pick('q', 'a')} in enumerate({xs}):")
            self.body(depth + 1)
        elif r < 0.95:
            self.line(depth, f"for {v} in {xs}:")
            self.body(depth + 1)
        else:
            self.line(depth, f"for q in drain({xs}):")
            self.body(depth + 1)
        self.loops -= 1

    def function(self, name: str = "f") -> list[str]:
        self.line(0, f"def {name}(xs: list[int], ys: list[int], a: int, b: int, c: int, box: Box, other: Box) -> int:")
        self.line(1, "t = 0")
        self.line(1, "w = u8(b)")
        self.line(1, "s = i8(c)")
        self.line(1, "bs = bytes([7, 200, 2])")
        self.line(1, "tb = [0] * 8")
        self.line(1, f"i = {self.r.choice(['0', '0', 'a', 'b', 'len(xs)'])}")
        self.line(1, f"j = {self.r.choice(['0', 'len(xs)', 'len(xs) - 1', 'c'])}")
        self.line(1, f"k = {self.r.choice(['0', '1', 'b'])}")
        self.line(1, f"zs = {self.r.choice(['[1, 2, 3]', '[0] * 5', 'list(xs)', '[q for q in xs]'])}")
        self.line(1, f"ws = {self.r.choice(['xs', 'ys', 'zs', 'box.xs'])}")
        if self.r.random() < 0.15:
            self.line(1, "def bump() -> None:")
            self.line(2, "nonlocal i")
            self.line(2, "i += 1")
            self.INTS = [*self.INTS]
            self.line(1, "bump()")
            if self.r.random() < 0.5:
                self.line(1, "grow(zs)")
        while self.budget > 0:
            self.stmt(1)
        self.line(1, "return t")
        return self.out

    def program(self) -> str:
        return PRELUDE + "\n".join(self.function()) + "\n"


BUILT = '''\
class Stop(BaseException):
    pass


steps = 0
seed = 1


def tick() -> None:
    global steps
    steps += 1
    if steps > 150:
        raise Stop()


def below(n: int) -> int:
    global seed
    seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
    return (seed >> 8) % n


def some() -> list[int]:
    return [below(7) - 1 for _ in range(below(9))]


def run(name: str, f: Callable[[list[int], list[int], int, int, int, Box, Box], int]) -> None:
    global steps
    for _ in range(12):
        steps = 0
        xs = some()
        ys = xs if below(3) == 0 else some()
        box = Box(xs if below(3) == 0 else some(), below(6) - 1)
        other = box if below(3) == 0 else Box(some(), 1)
        try:
            print(name, f(xs, ys, below(12) - 2, below(12) - 2, below(12) - 2, box, other), xs, ys)
        except Stop:
            print(name, "stopped")
        except IndexError:
            print(name, "IndexError", xs, ys)
        except ZeroDivisionError:
            print(name, "ZeroDivisionError", xs, ys)
        except ValueError:
            print(name, "ValueError")
        except AssertionError:
            print(name, "AssertionError")


'''


def built(exe: Path, out: Path, seed: int, count: int) -> int:
    """One program of [count] random functions, built both ways; the number of runs that differ."""
    functions = [Maker(random.Random(seed * 1_000_000 + 500_000 + i), built=True).function(f"f{i}") for i in range(count)]
    calls = "".join(f'    run("f{i}", f{i})\n' for i in range(count))
    source = (PRELUDE.replace("import Iterator", "import Callable, Iterator") + BUILT + "\n\n\n".join("\n".join(f) for f in functions)
              + f"\n\n\ndef main() -> None:\n{calls}\n\nmain()\n")
    file = out / f"built{seed}.py"
    file.write_text(source, encoding="utf-8", newline="\n")
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")}
    expected = subprocess.run([sys.executable, str(file)], capture_output=True, text=True, env=env)
    if expected.returncode != 0:
        print(f"FAIL {file.name} under CPython:\n{expected.stderr[-2000:]}")
        return 1
    wrong = 0
    for name, options, flags in (("assert-ranges", ["-X", "assert-ranges"], {}), ("asan", [], {"SNAKEHEAD_CLANG_FLAGS": "-fsanitize=address -O1"})):
        r = subprocess.run([str(exe), "run", "--native", *options, "--build-dir", str(out / f"built{seed}-{name}"), str(file)], capture_output=True, text=True, env={**env, **flags})
        same = r.returncode == 0 and r.stdout == expected.stdout
        lines = len(expected.stdout.splitlines())
        print(f"{file.name}, {name}: " + (f"{lines} lines as CPython's" if same else "DIFFERS from CPython"))
        if not same:
            wrong += 1
            pairs = zip(expected.stdout.splitlines(), [*r.stdout.splitlines(), *[""] * lines])
            print("\n".join([f"  CPython {a}\n  built   {b}" for a, b in pairs if a != b][:3]) + "\n" + r.stderr[-1500:])
    return wrong


sys.path.insert(0, str(ROOT / "cpython-compat"))      # the support package the programs import


def edge(rng: random.Random, bits: int) -> int:
    """A number beside the ends of an int of [bits] bits, or beside a half or an eighth of them."""
    e = bits - 1
    low, high = rng.choice([(-(2**e), 2**e - 1), (-(2**e), 2**e - 1), (-(2**(e - 1)), 2**(e - 1)), (-(2**(e - 3)), 2**(e - 3))])
    return low + rng.randint(0, 5) if rng.random() < 0.5 else high - rng.randint(0, 5)


def raise_in(thread: int, what: type[BaseException] | None) -> None:
    """[what] in [thread] at its next bytecode, as a signal's handler has it (Windows has no SIGALRM); None: no more."""
    ctypes.pythonapi.PyThreadState_SetAsyncExc(ctypes.c_ulong(thread), None if what is None else ctypes.py_object(what))


limited = False


def memory_limit(size: int) -> None:
    """At most [size] bytes for this process on Windows, which has no setrlimit: a job object of its own."""
    global limited
    if sys.platform != "win32" or limited:
        return
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.CreateJobObjectW.restype = kernel.GetCurrentProcess.restype = ctypes.c_void_p
    job = ctypes.c_void_p(kernel.CreateJobObjectW(None, None))
    # JOBOBJECT_EXTENDED_LIMIT_INFORMATION, of 144 bytes: LimitFlags at 16, ProcessMemoryLimit at 112
    limits = (ctypes.c_uint64 * 18)()
    limits[2], limits[14] = 0x100, size   # JOB_OBJECT_LIMIT_PROCESS_MEMORY
    if not kernel.SetInformationJobObject(job, 9, ctypes.byref(limits), ctypes.sizeof(limits)) \
            or not kernel.AssignProcessToJobObject(job, ctypes.c_void_p(kernel.GetCurrentProcess())):
        raise ctypes.WinError(ctypes.get_last_error())
    limited = True


def one(job: tuple[int, str, str, bool, int]) -> tuple[int, str, int, int, int]:
    """One random program: (its seed, what is wrong with it or "", tests made, operations proven, functions
    whose certificates are not all there)."""
    seed, exe, out, keep, wraps = job
    rng = random.Random(seed)
    source = Maker(rng, wraps=wraps).program() + "\n\nif __name__ == \"__main__\":\n    print(f([1], [2], 1, 2, 3, Box([1], 1), Box([2], 2)))\n"
    file = Path(out) / f"{'w' if wraps else 'p'}{seed}.py"
    file.write_text(source, encoding="utf-8", newline="\n")
    answers = Answers(Path(exe), file, *([f"--config=build.int={wraps}"] if wraps else []))
    if answers.error:
        if not keep:
            file.unlink()
        # a program the compiler refuses is none of this test's, but it must say so in its own words
        return seed, ("the compiler failed:\n" + answers.error) if answers.crashed or "error:" not in answers.error else "refused", 0, 0, 0
    made = 0
    wrong = ""
    run = Run()
    if answers.refused:
        return seed, "a certificate refused: " + answers.refused[0], 0, 0, 0

    def number(lo: int, hi: int) -> int:
        """An argument: small, or where ints wrap often one beside the ends of an int."""
        if not wraps or rng.random() < 0.6:
            return rng.randint(lo, hi)
        return edge(rng, wraps)

    def late(*_: object) -> None:
        raise Stop

    # an int shifted or a list doubled many times over: the run ends, not this process
    timer = None
    if resource is not None:
        resource.setrlimit(resource.RLIMIT_AS, (1 << 30, 1 << 30))
        signal.signal(signal.SIGALRM, late)
        signal.setitimer(signal.ITIMER_REAL, 2)
    else:
        memory_limit(1 << 30)
        timer = threading.Timer(2, raise_in, (threading.get_ident(), Stop))
        timer.start()
    try:
        env = tested(source, answers, "program", wraps)
        env.update(run.names(wraps))
        for _ in range(24):
            run.steps = 0
            lists = [[number(-1, 5) if wraps else rng.randint(-1, 5) for _ in range(rng.choice([0, 1, 2, 3, 5, 8]))] for _ in range(4)]
            if rng.random() < 0.3:
                lists[1] = lists[0]
            if rng.random() < 0.3:
                lists[2] = lists[0]
            box_type = env["Box"]
            box = box_type(lists[2], rng.randint(-1, 4))  # type: ignore[operator]
            other = box if rng.random() < 0.3 else box_type(lists[3], 1)  # type: ignore[operator]
            f = env["f"]
            a, b, c = (number(-2, 9) for _ in range(3))
            if wraps and rng.random() < 0.3:
                box.n = number(-1, 4)  # type: ignore[attr-defined]
            try:
                f(lists[0], lists[1], a, b, c, box, other)  # type: ignore[operator]
            except (Stop, IndexError, ZeroDivisionError, ValueError, AssertionError, OverflowError, MemoryError):
                pass
    except Wrong as e:
        wrong = str(e)
    except Stop:
        pass

    def no_timer() -> None:
        if timer is not None:
            timer.cancel()
            raise_in(threading.get_ident(), None)
        else:
            signal.setitimer(signal.ITIMER_REAL, 0)

    # (the time may be up in here too: the timer goes off once. With no call outside the try: an exception of another thread's comes at one)
    try:
        no_timer()
    except Stop:
        no_timer()
    made = run.made
    if not wrong and not keep:
        file.unlink()
    return seed, wrong, made, sum(len(g) for g in answers.goals.values()), len(answers.partial)


def with_threads(snakehead: Path) -> int:
    """What makes a program one with threads, whose lists in fields keep their checks: threading among its
    modules, -X threads-always, threads = true in [host], -X host-threads, and the HIR of such a program read back
    (also one where only the HIR names threading)."""
    failed = 0
    source = "import {}\n\n\nclass Box:\n    def __init__(self, xs: list[int]) -> None:\n        self.xs = xs\n\n\ndef total(b: Box) -> int:\n    t = 0\n    for i in range(len(b.xs)):\n        t += b.xs[i]\n    return t\n\n\nprint(total(Box([1, 2])), {}.one())\n"
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "stand_ins.py").write_text("def one() -> int:\n    return 1\n", encoding="utf-8")
        (t / "p.py").write_text(source.format("stand_ins", "stand_ins"), encoding="utf-8")

        def snk(*argv: str) -> str:
            r = subprocess.run([str(snakehead), *argv], capture_output=True, text=True, encoding="utf-8", cwd=t, stdin=subprocess.DEVNULL)
            if r.returncode != 0:
                raise SystemExit(f"snakehead {' '.join(argv)}: {r.stderr}")
            return r.stdout

        def unchecked(json_text: str) -> bool:
            (t / "p.json").write_text(json_text, encoding="utf-8")
            snk("emit", "cpp", "-X", "from-hir", "p.json", "-o", "out")
            return any(".unchecked(" in f.read_text(encoding="utf-8") for f in (t / "out").rglob("*.cpp"))

        (t / "q.py").write_text(source.format("threading", "threading").replace("threading.one()", "threading.get_ident() > 0"), encoding="utf-8")
        plain = snk("emit", "hir", "p.py")
        declared = snk("emit", "hir", "p.py", "-X", "host-threads")
        kept = "1 of 1 list indexes keep their bounds check"
        found = {
            "no threads: proven": kept not in snk("check", "--report=bounds", "p.py"),
            "-X host-threads": kept in snk("check", "--report=bounds", "-X", "host-threads", "p.py"),
            "no threads, from its HIR: proven": unchecked(plain),
            "-X host-threads, from its HIR": not unchecked(declared),
            "import threading": kept in snk("check", "--report=bounds", "q.py"),
            "import threading, threads = racy": kept in snk("check", "--report=bounds", '--config=build.threads="racy"', "q.py"),
            "every program with threads": kept in snk("check", "--report=bounds", "-X", "threads-always", "p.py"),
            "a module threading": not unchecked(plain.replace("stand_ins", "threading")),
        }
        (t / "snakehead.toml").write_text('[host]\nthreads = true\n', encoding="utf-8")
        found['[host]\nthreads = true'] = kept in snk("check", "--report=bounds", "p.py")
    for what, ok in found.items():
        if not ok:
            print(f"FAIL what makes a program one with threads: {what}")
            failed += 1
    print(f"{len(found) - failed} of {len(found)} ways to say a program has threads")
    return failed


def forged() -> int:
    """Certificates of what is false, written by hand, each by one way a careless checker would take it. The document
    they are made from is true: x = 0 on both sides of a join, then a loop that adds nothing to it."""
    def t(k: int, **cs: int) -> dict[str, Any]:
        return {"k": str(k), "cs": [["xy".index(a), str(c)] for a, c in cs.items()]}

    def by(goal: dict[str, Any] | None, *hyps: tuple[dict[str, Any], list[Any]]) -> dict[str, Any]:
        """The sum of [hyps] and the negated goal is below 0."""
        lines = list(hyps)
        if goal is not None:
            lines.append(({"k": str(-int(goal["k"]) - 1), "cs": [[a, str(-int(c))] for a, c in goal["cs"]]}, ["goal"]))
        return {"goal": goal, "hyps": [h for h, _ in lines], "why": [w for _, w in lines],
                "steps": [{"parts": [[i, "1"] for i in range(len(lines))], "div": "1"}]}

    def document() -> dict[str, Any]:
        """x: the join's atom (0 and 0, so 0 <= x <= 0); y: the loop's (x, then y), of which y >= 0 is kept."""
        zero, y = by(t(0)), t(0, y=1)
        function = {
            "name": "f", "complete": True,
            "atoms": [{"n": 1, "name": "x", "lo": "0", "hi": "0", "defs": []}, {"n": 3, "name": "y", "lo": None, "hi": None, "defs": []}],
            "facts": [{"n": 4, "t": y, "at": [2, 0], "meet": 1, "rule": None}],
            "meets": [{"k": "join", "age": 0, "at": [1, 0], "atoms": [{"atom": 0, "values": [t(0), t(0)]}], "unreached": [None, None],
                       "facts": [{"t": t(0, x=1), "fact": None, "edges": [zero, zero]}, {"t": t(0, x=-1), "fact": None, "edges": [zero, zero]}]},
                      {"k": "loop", "age": 2, "at": [2, 0], "atoms": [{"atom": 1, "values": [t(0, x=1), t(0, y=1)]}], "unreached": [None, None],
                       "facts": [{"t": y, "fact": 0, "edges": [by(t(0, x=1), (t(0, x=1), ["lo", 0])), by(y, (y, ["fact", 0]))]}]}],
            "goals": [{"k": "index_low", "at": [3, 0], "text": "0 <= y", "used": True, "node": 0, "of": None, "value": None, "proof": by(y, (y, ["fact", 0]))},
                      {"k": "index_high", "at": [3, 0], "text": "x < 1", "used": True, "node": 0, "of": None, "value": None,
                       "proof": by(t(0, x=-1), (t(0, x=-1), ["hi", 0]))}]}
        return {"format": "snakehead-relations", "version": 3, "modules": [{"module": "m", "file": "m.py", "functions": [function]}],
                "answers": [{"k": "inside", "node": 0, "at": [3, 0], "lo": None, "hi": None}]}

    never = t(-1)     # -1 >= 0

    def itself(at: Any) -> Callable[[dict[str, Any]], None]:
        """The loop keeps -1 >= 0, on both edges by the fact it is."""
        def change(f: dict[str, Any]) -> None:
            f["facts"][0]["t"] = never
            proof = {"goal": never, "hyps": [never], "why": [["fact", at]], "steps": [{"parts": [[0, "1"]], "div": "1"}]}
            f["meets"][1]["facts"] = [{"t": never, "fact": 0, "edges": [proof, proof]}]
            f["goals"] = []
        return change

    def twice(f: dict[str, Any]) -> None:
        """x is 0 and x is 1: then x >= 1."""
        one = by(t(0))
        f["atoms"][0].update(lo="1", hi=None)
        f["meets"][0].update(atoms=[{"atom": 0, "values": [t(v), t(v)]} for v in (0, 1)], facts=[{"t": t(-1, x=1), "fact": None, "edges": [one, one]}])
        f["goals"] = []

    def own_bound(f: dict[str, Any]) -> None:
        """1 <= x, as x is x on each side and 1 <= x."""
        proof = by(t(-1, x=1), (t(-1, x=1), ["lo", 0]))
        f["atoms"][0].update(lo="1", hi=None)
        f["meets"][0].update(atoms=[{"atom": 0, "values": [t(0, x=1), t(0, x=1)]}], facts=[{"t": t(-1, x=1), "fact": None, "edges": [proof, proof]}])
        f["goals"] = []

    def later_fact(f: dict[str, Any]) -> None:
        """1 <= x by a fact found after the join."""
        f["facts"].append({"n": 5, "t": never, "at": [9, 0], "meet": None, "rule": None})
        proof = {"goal": t(-1), "hyps": [never], "why": [["fact", 1]], "steps": [{"parts": [[0, "1"]], "div": "1"}]}
        f["atoms"][0].update(lo="1", hi=None)
        f["meets"][0]["facts"] = [{"t": t(-1, x=1), "fact": None, "edges": [proof, proof]}]
        f["goals"] = []

    def step(**change: Any) -> Callable[[dict[str, Any]], None]:
        return lambda f: f["goals"][0]["proof"]["steps"][0].update(change)

    wrong: dict[str, Callable[[dict[str, Any]], None]] = {
        "a loop's fact by itself": itself(0),
        "a loop's fact by itself, counted from the end": itself(-1),
        "a loop's fact by itself, as False": itself(False),
        "a new atom with two values": twice,
        "a join's bound by itself": own_bound,
        "a join's bound by a later fact": later_fact,
        "a join as young as its atom": lambda f: f["meets"][0].update(age=1),
        "atoms of one age": lambda f: f["atoms"][1].update(n=1),
        "an atom counted from the end": lambda f: f["goals"][1]["proof"]["why"][0].__setitem__(1, -2),
        "a lower bound of an atom counted from the end": lambda f: f["meets"][1]["facts"][0]["edges"][0]["why"][0].__setitem__(1, -2),
        "a bound of an atom past the last": lambda f: f["goals"][1]["proof"]["why"][0].__setitem__(1, 2),
        "a definition counted from the end": lambda f: (f["atoms"][0].update(defs=[t(0, x=-1)]),
                                                        f["goals"][1]["proof"]["why"].__setitem__(0, ["def", 0, -1])) and None,
        "a line counted from the end": step(parts=[[-2, "1"], [1, "1"]]),
        "a line as True": step(parts=[[0, "1"], [True, "1"]]),
        "a factor that is no whole number": step(parts=[[0, 1.5], [1, 1.5]]),
        "a divisor of zero": step(div="0"),
        "a reason with a place too many": lambda f: f["goals"][0]["proof"]["why"][0].append(0),
        "a key nobody knows": lambda f: f.update(trust=True),
        "complete, but not as a bool": lambda f: f.update(complete=1),
        "an index that may be negative, read as inside": lambda f: f["goals"][0].update(k="index_wrap"),
        "an operation counted from the end": lambda f: f["goals"][0].update(node=-1),
    }
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp, "p.json")

        def refused(text: str) -> bool:
            path.write_text(text, encoding="utf-8")
            return any(certificates.check(path)[1:])

        missed = ["the true one, refused"] if refused(json.dumps(document())) else []
        for what, change in wrong.items():
            j = document()
            change(j["modules"][0]["functions"][0])
            if what != "an index that may be negative, read as inside":
                j["answers"] = []     # (so that the function itself is what is refused)
            missed += [] if refused(json.dumps(j)) else [what]
        # (json takes the last of two)
        missed += [] if refused(json.dumps(document()).replace('"complete": true', '"complete": false, "complete": true')) else ["a key twice"]
    for what in missed:
        print(f"FAIL the checker of certificates takes a forged one: {what}")
    print(f"{len(wrong) + 2 - len(missed)} of {len(wrong) + 2} forged documents judged right")
    return len(missed)


def tampered(snakehead: Path) -> int:
    """The checker of the certificates refuses what it should: a proof of proven.py with one number changed, a
    line left out, or an answer whose proof is missing. (Another proof may still be right, as one with an unneeded hypothesis; these are not.)"""
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp, "p.json")

        def written(file: str) -> str:
            subprocess.run([str(snakehead), "check", "-X", "no-ast-compare", "-X", f"certificates={path}", str(ROOT / "tests/relations" / file)],
                           capture_output=True, check=True)
            return path.read_text(encoding="utf-8")

        texts = {"bisect": written("proven.py"), "pearson": written("bits.py"), "met": written("between.py")}

        def refused(change: Callable[[dict[str, Any]], None], function: str = "bisect") -> bool:
            j = json.loads(texts[function])
            change(next(f for m in j["modules"] for f in m["functions"] if f["name"] == function))
            path.write_text(json.dumps(j), encoding="utf-8")
            return any(certificates.check(path)[1:])

        def goal(f: dict[str, Any]) -> dict[str, Any]:
            found: dict[str, Any] = next(g["proof"] for g in f["goals"] if g["text"] == "mid < len(xs)")
            return found

        def loop(f: dict[str, Any]) -> dict[str, Any]:
            found: dict[str, Any] = next(m for m in f["meets"] if m["k"] == "loop" and m["facts"])
            return found

        def stronger(f: dict[str, Any]) -> None:
            goal(f)["goal"]["k"] = str(int(goal(f)["goal"]["k"]) - 1)

        def circular(f: dict[str, Any]) -> None:
            kept = next(k for k in loop(f)["facts"] if k["fact"] is not None)
            goal = kept["edges"][0]["goal"]
            negated = {"k": str(-int(goal["k"]) - 1), "cs": [[a, str(-int(c))] for a, c in goal["cs"]]}
            f["facts"][kept["fact"]]["t"] = kept["t"] = goal     # (its atoms have the entry's values: the same fact there)
            kept["edges"][0] = {"goal": goal, "hyps": [goal, negated], "why": [["fact", kept["fact"]], ["goal"]],
                                "steps": [{"parts": [[0, "1"], [1, "1"]], "div": "1"}]}
            kept["edges"][1:] = [kept["edges"][0] for _ in kept["edges"][1:]]
            loop(f)["facts"][:] = [kept]
            f["facts"] = [dict(x, meet=x["meet"] if i == kept["fact"] else None) for i, x in enumerate(f["facts"])]
            f["goals"].clear()

        def loose(f: dict[str, Any]) -> None:
            join = next(m for m in f["meets"] if m["k"] == "join" and any(f["atoms"][a["atom"]]["lo"] is not None for a in m["atoms"]))
            atom = next(f["atoms"][a["atom"]] for a in join["atoms"] if f["atoms"][a["atom"]]["lo"] is not None)
            atom["lo"] = str(int(atom["lo"]) + 1)

        cases: dict[str, Callable[[dict[str, Any]], None]] = {
            "a stronger goal": stronger,
            "a step left out": lambda f: goal(f)["steps"].pop(),
            "a negative factor": lambda f: goal(f)["steps"][0]["parts"][0].__setitem__(1, "-1"),
            "a hypothesis that is no fact": lambda f: goal(f)["hyps"][0].update(k="7"),
            "a loop's edge without a proof": lambda f: loop(f)["facts"][0]["edges"].__setitem__(1, None),
            "a loop's fact another one": lambda f: loop(f)["facts"][0]["t"].update(k="-3"),
            "a loop's value another one": lambda f: [v.update(k=str(int(v["k"]) - 9)) for a in loop(f)["atoms"] for v in a["values"]] and None,
            "a missing proof": lambda f: f.update(complete=False),
            "a loop's entry proven by the loop": circular,
        }
        def rule(f: dict[str, Any]) -> dict[str, Any]:
            found: dict[str, Any] = next(x["rule"] for x in f["facts"] if x["rule"] is not None)
            return found

        def unproven(change: Callable[[dict[str, Any]], None], file: str = "bisect") -> bool:
            j = json.loads(texts[file])
            change(j)
            path.write_text(json.dumps(j), encoding="utf-8")
            return any(r.startswith("UNPROVEN ") for r in certificates.check(path)[1])

        def forget(j: dict[str, Any], *kinds: str) -> None:
            answered = {a["node"] for a in j["answers"]}
            for f in (f for m in j["modules"] for f in m["functions"]):
                g = next((g for g in f["goals"] if g["k"] in kinds and g["node"] in answered), None)
                if g is not None:
                    f["goals"] = [h for h in f["goals"] if h["node"] != g["node"] or h["k"] != g["k"]]
                    return

        def widest(j: dict[str, Any]) -> dict[str, Any]:
            found: dict[str, Any] = next(a for a in j["answers"] if a["k"] == "range" and a["hi"] is not None)
            return found

        answers: dict[str, Callable[[dict[str, Any]], None]] = {
            "a removed check whose lower proof is missing": lambda j: forget(j, "index_low"),
            "a removed check whose upper proof is missing": lambda j: forget(j, "index_high"),
            "a removed check no proof names": lambda j: j["answers"][0].update(node=None),
            "a range cut whose proof is missing": lambda j: forget(j, "high"),
            "a range cut further than its proof": lambda j: widest(j).update(hi=str(int(widest(j)["hi"]) - 1)),
            "a removed check of a function that is refused": lambda j: next(
                f for m in j["modules"] for f in m["functions"] if f["name"] == "bisect").update(complete=False),
        }
        rules: dict[str, Callable[[dict[str, Any]], None]] = {
            "a rule's bits another number": lambda f: rule(f).update(bits=7),
            "a rule without a proof": lambda f: rule(f)["proofs"].pop(),
            "a rule of another operation": lambda f: rule(f).update(k="add"),
            "a rule's operand another one": lambda f: rule(f)["of"][0].update(k="1"),
        }
        missed = [what for what, change in cases.items() if not refused(change)]
        missed += [what for what, change in rules.items() if not refused(change, "pearson")]
        missed += [what for what, change in answers.items() if not unproven(change)]
        missed += [] if refused(loose, "met") else ["a join's atom with another lower bound"]
        missed += [] if not refused(lambda f: None, "pearson") else ["the document of bits.py as it was written"]
        missed += [] if not refused(lambda f: None) else ["the document as it was written"]
    for what in missed:
        print(f"FAIL the checker of certificates: {what}")
    count = len(cases) + len(rules) + len(answers) + 3
    print(f"{count - len(missed)} of {count} documents judged right by the checker of certificates")
    return len(missed)


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--fuzz", type=int, default=400)
    ap.add_argument("--wraps", type=int, help="random programs with ints of --bits bits that wrap; half of --fuzz without it")
    ap.add_argument("--bits", type=int, choices=[64, 32], default=64)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("-j", "--jobs", type=int, default=4)
    ap.add_argument("--keep", action="store_true")
    ap.add_argument("--build", type=int, default=0)
    args = ap.parse_args()
    failed = 0
    files = sorted((ROOT / "tests" / "relations").glob("*.py"))
    reports: list[tuple[Path, Path, list[str]]] = [(f, f.with_suffix(".txt"), []) for f in files] + [(f, f.with_suffix(".threads.txt"), ["-X", "host-threads"]) for f in files if f.stem == "threads"]
    reports += [(f, f.with_suffix(f".wrap{n}.txt"), [f"--config=build.int={n}"]) for f in files for n in {"wraps": ("64",), "wraps_narrow": ("64", "32"), "wraps_constants": ("64", "32")}.get(f.stem, ())]
    for f, expected, options in reports:
        r = subprocess.run([str(args.snakehead), "check", "-X", "no-ast-compare", "--report=bounds", "--report=relations", *options, str(f)], capture_output=True, text=True)
        got = "".join(line + "\n" for line in r.stdout.splitlines() if not line.endswith(": ok"))
        if args.update and r.returncode == 0:
            expected.write_text(got, encoding="utf-8", newline="\n")
        elif r.returncode != 0 or got != expected.read_text(encoding="utf-8"):
            print(f"FAIL {expected.name}\n{r.stderr}{got}")
            failed += 1
    print(f"{len(reports) - failed} of {len(reports)} reports of relations equal")

    failed += with_threads(args.snakehead.resolve())
    failed += forged()
    failed += tampered(args.snakehead.resolve())

    # their answers, and those of tests/ranges, against this Python
    for f in [*files, *sorted((ROOT / "tests" / "ranges").glob("*.py"))]:
        source = f.read_text(encoding="utf-8")
        answers = Answers(args.snakehead, f)
        for what in answers.refused + answers.partial:
            print(f"FAIL {f.name}: a certificate refused: {what}")
            failed += 1
        run = Run()
        run.steps = -10**9
        try:
            tree = Test(source, answers).visit(ast.parse(source))
            env: dict[str, object] = {"__name__": "__main__", **run.names()}
            with redirect_stdout(io.StringIO()):
                exec(compile(ast.fix_missing_locations(tree), str(f), "exec"), env)
        except Wrong as e:
            print(f"WRONG {f.name}: {e}")
            failed += 1
        except SystemExit:
            pass
        print(f"{f.parent.name}/{f.name}: {run.made} answers held, {answers.proofs} certificates checked")

    out = ROOT / "build" / "relations"
    out.mkdir(parents=True, exist_ok=True)
    for count, wraps in ((args.fuzz, 0), (args.fuzz // 2 if args.wraps is None else args.wraps, args.bits)):
        if count == 0:
            continue
        jobs = [(args.seed * 1_000_000 + i, str(args.snakehead), str(out), args.keep, wraps) for i in range(count)]
        refused = made = goals = wrong = partial = 0
        with ProcessPoolExecutor(args.jobs) as ex:
            for seed, what, n, g, p in ex.map(one, jobs, chunksize=8):
                refused += what == "refused"
                made += n
                goals += g
                partial += p
                if what and what != "refused":
                    wrong += 1
                    if wrong <= 10:
                        print(f"WRONG build/relations/{'w' if wraps else 'p'}{seed}.py: {what}")
        print(f"random programs{f', ints of {wraps} bits that wrap' if wraps else ''}: {count - refused} run ({refused} refused), {goals} goals proven, {made} answers tested, "
              f"{wrong} programs wrong, {partial} without all their certificates")
        if partial > 1 + count // 500:   # (one past the limits of the analysis, now and then)
            print("FAIL too many programs without all their certificates")
            failed += 1
        failed += wrong
    if args.build:
        out = ROOT / "build" / "relations"
        out.mkdir(parents=True, exist_ok=True)
        failed += built(args.snakehead.resolve(), out, args.seed, args.build)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
