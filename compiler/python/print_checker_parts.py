# SPDX-License-Identifier: MIT
"""Runs the port of the checker's parts that depend on nothing else of it (folding.py, ranges.py,
range_walk.py,
format_parse.py, jobs_check.py, type_ops.py), in the form of
compiler/ocaml/tests/checker_parts/parts.ml, to compare with the OCaml's (tests/checker_parts_test.py).

    print_checker_parts.py [--int big|64|32] QUESTIONS OUTPUT
    print_checker_parts.py [--int big|64|32] --hir LIST          lines of `JSON OUTPUT`"""

from __future__ import annotations

import sys

from base.hostio import read_text, write_text
from base.json_value import parse
from hir import type_ops
from hir.folding import Folded, Folding, Ints
from hir.hir import (
    Arith,
    Cls,
    ConstRef,
    Expr,
    Func,
    IntLit,
    Neg,
    Param,
    Program,
    Stmt,
    TArray,
    TClass,
    TCoro,
    TDict,
    TDictView,
    TEnum,
    TFrozenSet,
    TFunc,
    TGen,
    TInt,
    TIter,
    TJob,
    TList,
    TLiteral,
    TNone,
    TOptional,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TType,
    TUnion,
    TVar,
    Ty,
    children,
    generic_of,
    stmt_exprs,
    sub_blocks,
)
from hir.hir_json import read_document
from hir.type_names import ty_name
from hir.type_ops import OneOf, Ordered, Types, Unifier, Upper, is_plain, maybe_item
from semantic import jobs_check
from semantic.format_parse import Argument, Conversion, End, FormatError, Lookup, Percent, Template, Text, spec_error
from semantic.jobs_check import JobError, check_job
from semantic.range_walk import Analysis, Info
from semantic.ranges import NEG_INF, POS_INF, Bound, Range, Ranges, fin, show_bound
from syntax.pyast import Loc, SourceError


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

    def info(self, i: Info) -> str:
        return f"{self.show(i.range)} {i.held}"

    def ranges_of(self, p: Program, name: str, params: list[Param], body: list[Stmt]) -> str:
        """A text is its place."""
        a = Analysis(self.ranges, p.enums, lambda line, col: f"{line}:{col}", [q.var for q in params], body)
        out = [f"ranges of {name}\n"]
        for v in a.locals:
            how = v.how if v.has_range else "none " + v.how
            out.append(f"  {v.var.name} from {v.first_line}: {self.info(v.info)}; {how}\n")
        lines: list[str] = []
        for x in a.walk.exprs.values():
            lines.append(f"  expr {x.line}:{x.col} {self.info(x.info)}\n")
        for x in a.walk.augs.values():
            lines.append(f"  aug {x.line}:{x.col} {self.info(x.info)}\n")
        for x in a.walk.reads:
            lines.append(f"  read {x.line}:{x.col} {self.info(x.info)}\n")
        for x in a.walk.conversions:
            lines.append(f"  plain {x.line}:{x.col} {self.info(x.info)}\n")
        return "".join(out + sorted(lines))

    def program_ranges(self, p: Program) -> str:
        out: list[str] = []
        for f in functions_of(p):
            out.append(self.ranges_of(p, f.name, f.params, f.body))
        for m in p.modules:
            for c in m.classes:
                for me in c.methods:
                    out.append(self.ranges_of(p, f"{c.name}.{me.name}", me.params, me.body))
        return "".join(out)

    def constants(self, p: Program) -> str:
        out: list[str] = []
        for m in p.modules:
            for f in m.funcs + m.closures + m.method_closures:
                self.block(f.body, out)
            for c in m.classes:
                for me in c.methods:
                    self.block(me.body, out)
        return "".join(sorted(out))


def functions_of(p: Program) -> list[Func]:
    """(Hir.program_funcs' order.)"""
    funcs: list[Func] = []
    for m in p.modules:
        funcs += m.funcs
    for m in p.modules:
        funcs += m.closures
    for m in p.modules:
        funcs += m.method_closures
    return funcs


def jobs(p: Program) -> str:
    """Each function of the program as a job: whether it may be one."""
    out = "program: "
    try:
        jobs_check.program(p)
        out += "may be a job\n"
    except JobError as e:
        out += f"{e.line}:{e.col} {e.text}\n"
    for f in functions_of(p):
        try:
            check_job(p, f.line, f)
            out += f"{f.name}: may be a job\n"
        except JobError as e:
            out += f"{f.name}: {e.line}:{e.col} {e.text}\n"
    return out


class TypeAnswers:
    """The operations on types (type_ops.py), on the types of a program."""

    def __init__(self, p: Program) -> None:
        self.p = p
        self.types = Types(p)
        self.found: dict[str, Ty] = {}
        self.out: list[str] = []
        self.log = ""

    def spelled_all(self, ts: list[Ty]) -> str:
        return ",".join([self.spelled(t) for t in ts])

    def spelled(self, t: Ty) -> str:
        """A type with each class's module, and its Self told from it."""
        item = maybe_item(t)
        if item is not None:
            return f"maybe[{self.spelled(item)}]"
        match t:
            case TClass(i):
                c = self.p.classes[i]
                g = generic_of(c)
                end = "#self" if c.is_self else "" if c.origin is None else f"[{self.spelled_all(c.targs)}]"
                return f"{g.module}.{g.name}{end}"
            case TEnum(i):
                return f"{self.p.enums[i].module}.{self.p.enums[i].name}"
            case TList(u):
                return f"list[{self.spelled(u)}]"
            case TArray(u):
                return f"array[{self.spelled(u)}]"
            case TSet(u):
                return f"set[{self.spelled(u)}]"
            case TFrozenSet(u):
                return f"frozenset[{self.spelled(u)}]"
            case TOptional(u):
                return f"opt[{self.spelled(u)}]"
            case TIter(u):
                return f"iter[{self.spelled(u)}]"
            case TTupleOf(u):
                return f"tupleof[{self.spelled(u)}]"
            case TCoro(u):
                return f"coro[{self.spelled(u)}]"
            case TJob(u):
                return f"job[{self.spelled(u)}]"
            case TType(u):
                return f"type[{self.spelled(u)}]"
            case TTuple(ts):
                return f"tuple[{self.spelled_all(list(ts))}]"
            case TUnion(ts):
                return f"union[{self.spelled_all(list(ts))}]"
            case TDict(k, v):
                return f"dict[{self.spelled(k)},{self.spelled(v)}]"
            case TDictView(w, k, v):
                return f"dict_{w}[{self.spelled(k)},{self.spelled(v)}]"
            case TGen(y, s, r):
                return f"gen[{self.spelled(y)},{self.spelled(s)},{self.spelled(r)}]"
            case TFunc(params, r):
                return f"func[{self.spelled_all(list(params))};{self.spelled(r)}]"
            case TVar(n):
                return "$" + n
            case TLiteral(b, _):
                return self.spelled(b) + ty_name(self.p, t)
            case _:
                return ty_name(self.p, t)

    # -- the types of the program's fields, functions and expressions --

    def add(self, t: Ty) -> None:
        s = self.spelled(t)
        if s not in self.found:
            self.found[s] = t

    def expr(self, x: Expr) -> None:
        self.add(x.ty)
        for y in children(x):
            self.expr(y)

    def block(self, ss: list[Stmt]) -> None:
        for s in ss:
            for x in stmt_exprs(s):
                self.expr(x)
            for b in sub_blocks(s):
                self.block(b)

    def collect(self) -> None:
        for m in self.p.modules:
            for f in m.funcs + m.closures + m.method_closures:
                for q in f.params:
                    self.add(q.ty)
                self.add(f.result)
                self.block(f.body)
            for c in m.classes:
                self.add(TClass(c.index))
                for fd in c.fields:
                    self.add(fd.ty)
                for me in c.methods:
                    for q in me.params:
                        self.add(q.ty)
                    self.add(me.result)
                    self.block(me.body)

    def vars(self, t: Ty, out: dict[str, bool]) -> None:
        match t:
            case TVar(n):
                out[n] = True
            case TClass(i):
                for u in self.p.classes[i].targs:
                    self.vars(u, out)
            case _:
                pass

    def bounds(self, all_types: list[Ty]) -> None:
        """The type parameters have bounds of each sort in turn."""
        names: dict[str, bool] = {}
        a_class: Ty | None = None
        for t in all_types:
            self.vars(t, names)
            match t:
                case TClass(i) if a_class is None and self.p.classes[i].origin is None:
                    a_class = t
                case _:
                    pass
        for k, n in enumerate(sorted(names)):
            if k % 5 == 1:
                self.types.bounds[n] = Upper(TInt())
            elif k % 5 == 2:
                self.types.bounds[n] = OneOf((TInt(), TStr()))
            elif k % 5 == 3:
                self.types.bounds[n] = Ordered()
            elif k % 5 == 4 and a_class is not None:
                self.types.bounds[n] = Upper(a_class)

    # -- the answers --

    def flags(self, bs: list[bool]) -> str:
        return "".join(["1" if b else "0" for b in bs])

    def named(self, c: Cls | None) -> str:
        return "-" if c is None else self.spelled(TClass(c.index))

    def union(self, a: Ty, b: Ty) -> str:
        try:
            return self.spelled(self.types.union(Loc(9, 0, 0, 0), [(Loc(1, 0, 0, 0), a), (Loc(2, 0, 0, 0), b)]))
        except SourceError as e:
            return f"error {e.loc.line} {e.text}"

    def key(self, what: str, t: Ty) -> str:
        try:
            self.types.require_hashable(what, Loc(1, 0, 0, 0), t)
            return "fine"
        except SourceError as e:
            return f"error {e.loc.line} {e.text}"

    def one(self, k: int, s: str, t: Ty) -> None:
        q = self.types
        first = [q.is_reference(t), q.compared_by_eq(t), q.own_eq(t), q.hashable(t), q.ordered(t), q.mentions_any(t)]
        second = [q.mentions_self(t), q.has_type_var(t), q.any_reads_as(t), q.unboxable(t) == "", q.dyn_tuple_item(t)]
        third = [q.dyn_reads_as(t), q.dyn_union_member(t), q.immutable(t), q.deep_copied(t)]
        self.out.append(f"{s}: {self.flags(first + second + third)}")
        self.out.append(f"  any {q.unboxable(t)}")
        self.out.append(f"  is {self.named(q.class_of(t))}")
        self.out.append(f"  key {self.key(['', 'key', 'element'][k % 3], t)}")
        self.out.append(f"  mapped {self.spelled(q.map_type(lambda u: TOptional(u), t))}")
        self.out.append(f"  none {self.union(t, TNone())}")
        match t:
            case TClass(i):
                self.of_class(self.p.classes[i])
            case TUnion(ts):
                self.out.append(f"  union {self.flags([q.union_eq_ok(ts), all(is_plain(self.p, u) for u in ts)])}")
            case _:
                pass

    def of_class(self, c: Cls) -> None:
        q = self.types
        eq = type_ops.generated_eq(c)
        asked = [eq is not None, type_ops.generates_eq(c), type_ops.eq_dispatches(c), type_ops.hashed_by_fields(c)]
        roots = f"root {self.named(type_ops.eq_root(c))} identity {self.named(type_ops.identity_root(c))}"
        own = self.spelled(q.member_type(c, TClass(q.self_class(c).index)))
        flags = self.flags(asked + [type_ops.hash_or_eq_below(c)])
        self.out.append(f"  class {flags} eq {self.named(eq)} {roots} self {own}")
        for f in generic_of(c).fields:
            self.out.append(f"  .{f.name} {self.spelled(q.member_type(c, f.ty))}")

    def bound(self, name: str, t: Ty) -> None:
        self.log += f" {name}={self.spelled(t)}"

    def leaf(self, a: Ty, b: Ty) -> None:
        self.log += f" {self.spelled(a)}/{self.spelled(b)}"

    def two(self, s: str, t: Ty, r: str, u: Ty) -> None:
        q = self.types
        self.log = ""
        Unifier(q, lambda name: True, self.bound, self.leaf).unify(t, u)
        asked = [q.assignable(t, u), q.member_of_union(t, u), q.satisfies(u, Upper(t)), q.satisfies(u, OneOf((t, TInt())))]
        self.out.append(f"{s} <- {r}: {self.flags(asked + [q.satisfies(u, Ordered())])}{self.log}")
        self.out.append(f"  | {self.union(t, u)}")

    def text(self) -> str:
        self.collect()
        spellings = sorted(self.found)
        all_types = [self.found[s] for s in spellings]
        self.bounds(all_types)
        classes: list[Cls] = []
        for t in all_types:
            match t:
                case TClass(i):
                    classes.append(self.p.classes[i])
                case _:
                    pass
        self.types.instances = [c for c in classes if type_ops.is_instance(c)]
        for c in classes:
            if len(c.tparams) > 0 and self.types.inside is None:
                self.types.inside = c  # its body is being read
        for k, t in enumerate(all_types):
            self.one(k, spellings[k], t)
        # pairs of some of them, spread over the list
        step = max(1, (len(all_types) + 44) // 45)
        some = [i for i in range(len(all_types)) if i % step == 0]
        for i in some:
            for j in some:
                self.two(spellings[i], all_types[i], spellings[j], all_types[j])
        for proto in classes:
            if type_ops.is_kind(proto, "protocol"):
                for c in classes:
                    why = self.types.conform_error(c, proto)
                    self.out.append(f"{self.named(c)} as {self.named(proto)}: {'conforms' if why == '' else why}")
        return "\n".join(self.out) + "\n" if len(self.out) > 0 else ""


def main() -> None:
    sys.setrecursionlimit(100_000)
    args = sys.argv[1:]
    size = "big"
    if len(args) > 1 and args[0] == "--int":
        size = args[1]
        args = args[2:]
    if len(args) != 2:
        print("usage: print_checker_parts.py [--int big|64|32] QUESTIONS OUTPUT | --hir LIST")
        sys.exit(2)
    printer = Printer(Ints(64 if size == "big" else int(size), size == "big"))
    if args[0] == "--hir":
        for job in read_text(args[1]).splitlines():
            path, _, out = job.partition(" ")
            p = read_document(parse(read_text(path)), True).program
            write_text(out, printer.constants(p) + jobs(p) + printer.program_ranges(p) + TypeAnswers(p).text())
    else:
        write_text(args[1], "".join([printer.question(q) + "\n" for q in read_text(args[0]).splitlines()]))


if __name__ == "__main__":
    main()
