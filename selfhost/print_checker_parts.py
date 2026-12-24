# SPDX-License-Identifier: MIT
"""Runs the port of the checker's parts that depend on nothing else of it (folding.py, ranges.py,
format_parse.py, jobs_check.py), in the form of
compiler/tests/checker_parts/parts.ml, to compare with the OCaml's (tests/checker_parts_test.py).

    print_checker_parts.py [--no-bigint] QUESTIONS OUTPUT
    print_checker_parts.py [--no-bigint] --hir LIST          lines of `JSON OUTPUT`"""

from __future__ import annotations

import sys

import jobs_check
from folding import Folded, Folding, Ints
from format_parse import Argument, Conversion, End, FormatError, Lookup, Percent, Template, Text, spec_error
from hir import Arith, ConstRef, Expr, Func, IntLit, Neg, Program, Stmt, TInt, children, stmt_exprs, sub_blocks
from hir_json import read_document
from hostio import read_text, write_text
from jobs_check import JobError, check_job
from json_value import parse
from ranges import NEG_INF, POS_INF, Bound, Range, Ranges, fin, show_bound


def number(n: int | None) -> str:
    if n is None:
        return "-"
    # (a long one by its length and last digits: Python writes no int of more than 4,300)
    return str(n) if n.bit_length() <= 2000 else f"{n.bit_length()} bits, {n & (1 << 64) - 1}"


def flag(b: bool) -> str:
    return "true" if b else "false"


def int_expr(n: int) -> Expr:
    return Expr(IntLit(n), TInt())


def bound(s: str) -> Bound:
    return NEG_INF if s == "-inf" else POS_INF if s == "inf" else fin(int(s))


def exact_bound(b: Bound) -> str:
    return show_bound(b) if b.inf != 0 else str(b.n)


def literal(s: bytes) -> str:
    return "'" + s.hex() + "'"


def template(text: bytes) -> str:
    """What the parser asks as it goes, then the parts, or the error."""
    asked = ""
    parts: list[str] = []
    begun: list[str] = []  # the values of the fields not ended yet
    inner: list[str] = []  # the fields ended inside the one being read
    try:
        for x in Template(text).pieces():
            match x:
                case Text(s):
                    parts.append(literal(s))
                case Argument(k, name):
                    asked += f"arg {name.hex() if k < 0 else str(k)};"
                    begun.append("x" + name.hex() if k < 0 else str(k))
                case Lookup(name, is_key):
                    shown = f"[{name.hex()}]" if is_key else "." + name.hex()
                    asked += shown + ";"
                    begun[-1] += shown
                case End(conversion, spec):
                    ended = [inner.pop(0) if p is None else literal(p) for p in spec]
                    how = (
                        ""
                        if len(spec) == 0
                        else ":" + ended[0]
                        if spec != [None] and len(spec) == 1
                        else f":({' '.join(ended)})"
                    )
                    part = f"{{{begun.pop()}!{conversion}{how}}}"
                    asked += part + ";"
                    if len(begun) > 0:
                        inner.append(part)
                    else:
                        parts.append(part)
    except FormatError as e:
        return f"{asked} error {e.text}"
    return f"{asked} = {' '.join(parts)}"


def percent(text: bytes) -> str:
    asked = ""
    parts: list[str] = []
    try:
        for x in Percent(text).pieces():
            match x:
                case Text(s):
                    parts.append(literal(s))
                case Conversion() as c:
                    key = "-" if c.key is None else "k" + c.key.hex()
                    precision = "-" if c.precision is None else "p" + c.precision
                    stars = f"{flag(c.star_width)}:{flag(c.star_precision)}"
                    part = f"%({key}){c.character}:{c.spec}:{precision}:{stars}:{c.flags}:{c.width}"
                    asked += part + ";"
                    parts.append(part)
    except FormatError as e:
        return f"{asked} error {e.text}"
    return f"{asked} = {' '.join(parts)}"


class Printer:
    def __init__(self, ints: Ints) -> None:
        self.folding = Folding(ints)
        self.ranges = Ranges(ints)

    def folded(self, k: Folded | None) -> str:
        if k is None:
            return "-"
        return f"{k.value},{flag(k.consistent)},{flag(self.folding.is_cpython(k))}"

    def expression(self, x: Expr) -> str:
        f = self.folding
        first = f"{number(f.const_value(x))} {number(f.const_big(x))} {flag(f.folds(x))}"
        return f"{first} {flag(f.exact(x))} {self.folded(f.folded(x))}"

    def range(self, op: str, a: Range, b: Range, n: int | None) -> Range:
        r = self.ranges
        match op:
            case "neg":
                return r.neg(a)
            case "abs":
                return r.abs(a)
            case "min":
                return r.min(a, b)
            case "max":
                return r.max(a, b)
            case "hull":
                return r.hull(a, b)
            case _:
                return r.binop(op, a, b, n)

    def show(self, r: Range) -> str:
        exact = f"[{exact_bound(r.lo)}, {exact_bound(r.hi)}] = [{show_bound(r.lo)}, {show_bound(r.hi)}]"
        return f"{exact} {self.ranges.held(r)} {flag(self.ranges.small(r))}" + ("" if r.why == "" else " " + r.why)

    def question(self, line: str) -> str:
        words = line.split(" ")
        match words:
            case ["fold", op, a, b]:
                w = self.folding.wrapped(op, int(a), int(b))
                return "-" if w is None else f"{w.value} {flag(w.differs)}"
            case ["big", op, a, b]:
                return self.expression(Expr(Arith(op, int_expr(int(a)), int_expr(int(b))), TInt()))
            case ["nested", op, a, b, op2, c]:
                inner = Expr(Arith(op, int_expr(int(a)), int_expr(int(b))), TInt())
                x = int_expr(int(c))
                left = self.expression(Expr(Arith(op2, inner, x), TInt()))
                return left + " | " + self.expression(Expr(Arith(op2, x, Expr(Neg(inner), TInt())), TInt()))
            case ["range", op, alo, ahi, blo, bhi, n]:
                first = self.ranges.make(bound(alo), bound(ahi), "a")
                second = self.ranges.make(bound(blo), bound(bhi), "b")
                return self.show(self.range(op, first, second, None if n == "-" else int(n)))
            case ["template", text]:
                return template(bytes.fromhex(text))
            case ["percent", text]:
                return percent(bytes.fromhex(text))
            case ["spec", text]:
                found = [spec_error(kind, bytes.fromhex(text).decode("utf-8")) for kind in ("str", "float", "int")]
                return " | ".join(["fine" if e == "" else e for e in found])
            case _:
                raise ValueError(line)

    # -- a program's constant expressions, by their places --

    def expr(self, x: Expr, out: list[str]) -> None:
        match x.e:
            case Arith() | Neg() | ConstRef():
                out.append(f"{x.line} {x.col} {self.expression(x)}\n")
            case _:
                pass
        for y in children(x):
            self.expr(y, out)

    def block(self, ss: list[Stmt], out: list[str]) -> None:
        for s in ss:
            for x in stmt_exprs(s):
                self.expr(x, out)
            for b in sub_blocks(s):
                self.block(b, out)

    def constants(self, p: Program) -> str:
        out: list[str] = []
        for m in p.modules:
            for f in m.funcs + m.closures + m.method_closures:
                self.block(f.body, out)
            for c in m.classes:
                for me in c.methods:
                    self.block(me.body, out)
        return "".join(sorted(out))


def jobs(p: Program) -> str:
    """Each function of the program as a job: whether it may be one."""
    out = "program: "
    try:
        jobs_check.program(p)
        out += "may be a job\n"
    except JobError as e:
        out += f"{e.line}:{e.col} {e.text}\n"
    funcs: list[Func] = []
    for m in p.modules:
        funcs += m.funcs
    for m in p.modules:
        funcs += m.closures
    for m in p.modules:
        funcs += m.method_closures
    for f in funcs:
        try:
            check_job(p, f.line, f)
            out += f"{f.name}: may be a job\n"
        except JobError as e:
            out += f"{f.name}: {e.line}:{e.col} {e.text}\n"
    return out


def main() -> None:
    sys.setrecursionlimit(100_000)
    args = sys.argv[1:]
    big = True
    if len(args) > 0 and args[0] == "--no-bigint":
        big = False
        args = args[1:]
    if len(args) != 2:
        print("usage: print_checker_parts.py [--no-bigint] QUESTIONS OUTPUT | --hir LIST")
        sys.exit(2)
    printer = Printer(Ints(64, big))
    if args[0] == "--hir":
        for job in read_text(args[1]).splitlines():
            path, _, out = job.partition(" ")
            p = read_document(parse(read_text(path))).program
            write_text(out, printer.constants(p) + jobs(p))
    else:
        write_text(args[1], "".join([printer.question(q) + "\n" for q in read_text(args[0]).splitlines()]))


if __name__ == "__main__":
    main()
