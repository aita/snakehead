# SPDX-License-Identifier: MIT
"""The differences from CPython that the compiler can see at a place, as warnings (cpython_diffs in
compiler/ocaml/src/semantic/passes.ml, SPEC.md 8.1): after the effects pass, which says which functions are recursive."""

from __future__ import annotations

import math
from dataclasses import dataclass

from hir.callgraph import func_key, meth_key
from hir.folding import Folding
from hir.hidden import is_made
from hir.hir import (
    Arith,
    AugField,
    AugIndex,
    AugLocal,
    Builtin,
    Call,
    CBuiltin,
    CFunc,
    Chain,
    Cls,
    Compare,
    Expr,
    Format,
    Func,
    Module,
    Stmt,
    TClass,
    TDict,
    TDictView,
    TFloat,
    TFrozenSet,
    TFunc,
    TList,
    ToFloat,
    TOptional,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TUnion,
    Ty,
    children,
    generic_of,
    stmt_exprs,
    sub_blocks,
)
from semantic.effects import Effects

SORTS = {
    "snakehead::sorted": True,
    "snakehead::sorted_by": True,
    "sort": True,
    "sort_by": True,
    "snakehead::list_min": True,
    "snakehead::list_max": True,
    "snakehead::list_min_or": True,
    "snakehead::list_max_or": True,
    "snakehead::list_min_by": True,
    "snakehead::list_max_by": True,
    "snakehead::min_by": True,
    "snakehead::max_by": True,
}
SEARCHES = {
    "index": True,
    "count": True,
    "remove": True,
    "snakehead::py_index": True,
    "snakehead::py_count": True,
    "snakehead::py_remove": True,
}
TRACEBACK_TEXTS = ["format_exception", "format_exc", "format_tb", "extract_tb", "print_exception", "print_exc"]

COMPARE_THEMSELVES = "compare the floats themselves, testing math.isnan() first"
NEEDS_A_SEED = "needs a seed: PYTHONHASHSEED=0 for CPython and SNAKEHEAD_HASH_SEED=0 for the program"


@dataclass(frozen=True)
class Difference:
    file: str
    line: int
    col: int
    what: str
    hint: str
    once: str  # a cause that does not depend on the place, printed once in a build; ""


def holds_float(t: Ty) -> bool:
    match t:
        case TFloat():
            return True
        case TTuple(ts) | TUnion(ts):
            return any(holds_float(u) for u in ts)
        case TTupleOf(u) | TList(u) | TOptional(u) | TDict(_, u):
            return holds_float(u)
        case _:
            return False


def float_container(t: Ty) -> bool:
    """A container of floats, itself or a union's member (a float alone compares by value in CPython too)."""
    match t:
        case TTuple() | TTupleOf() | TList():
            return holds_float(t)
        case TUnion(ts):
            return any(holds_float(u) if isinstance(u, TDict) else float_container(u) for u in ts)
        case _:
            return False


def has_str(t: Ty) -> bool:
    match t:
        case TStr():
            return True
        case TTuple(ts):
            return any(has_str(u) for u in ts)
        case TTupleOf(u) | TFrozenSet(u):
            return has_str(u)
        case _:
            return False


def str_set(t: Ty) -> bool:
    """A set of strs, alone or in a container."""
    match t:
        case TSet(u) | TFrozenSet(u):
            return has_str(u) or str_set(u)
        case TList(u) | TTupleOf(u) | TOptional(u) | TDictView(_, _, u):
            return str_set(u)
        case TDict(k, v):
            return str_set(k) or str_set(v)
        case TTuple(ts) | TUnion(ts):
            return any(str_set(u) for u in ts)
        case _:
            return False


class MayDiffer:
    """`cleanup`: the generators (their indexes) that yield inside try/finally or with, as their syntax trees say
    (ast_walk.yield_in_cleanup), but those a @contextmanager function was made of, which its __exit__ finishes."""

    def __init__(self, effects: Effects, folding: Folding, cleanup: dict[int, bool]) -> None:
        self.effects = effects
        self.p = effects.program
        self.folding = folding
        self.cleanup = cleanup
        self.file = ""
        self.warned: dict[tuple[str, int, int], bool] = {}  # the functions on a cycle, by module and place
        self.found: dict[Difference, bool] = {}

    def warn(self, line: int, col: int, what: str, hint: str, once: str = "") -> None:
        self.found[Difference(self.file, line, col, what, hint, once)] = True

    # -- floats --

    def tuple_float(self, t: Ty) -> bool:
        """A tuple holding a float, which CPython compares with an identity test first, or a NamedTuple or a dataclass
        ordered as a tuple of its fields with one."""
        match t:
            case TTuple(ts):
                return any(holds_float(u) or self.tuple_float(u) for u in ts)
            case TTupleOf(u) | TList(u):
                return holds_float(u)  # (a list ordered item by item)
            case TClass(i):
                c = self.p.classes[i]
                if generic_of(c).kind == "named_tuple":
                    return any(holds_float(f.ty) or self.tuple_float(f.ty) for f in c.fields)
                compared = [f for f in generic_of(c).dfields if f.in_compare and not f.init_var]
                return c.dataclass and any(holds_float(f.ty) or self.tuple_float(f.ty) for f in compared)
            case _:
                return False

    def is_tuple_class(self, t: Ty) -> bool:
        match t:
            case TClass(i):
                return generic_of(self.p.classes[i]).kind == "named_tuple"
            case _:
                return False

    def tuples(self, line: int, col: int) -> None:
        what = "comparing tuples of floats takes nans of the same bits as equal, where CPython takes the same nan object only"
        self.warn(line, col, f"{what} (SPEC.md 4.3 row 8)", COMPARE_THEMSELVES)

    def floats(self, x: Expr) -> None:
        what = "comparing floats takes nans of the same bits as equal, where CPython finds the same nan object only (SPEC.md 4.3 row 8a)"
        self.warn(x.line, x.col, what, COMPARE_THEMSELVES)

    def containers(self, x: Expr) -> None:
        what = "comparing containers of floats takes nans of the same bits as equal, where CPython takes the same nan object only"
        self.warn(x.line, x.col, f"{what} (SPEC.md 4.3 rows 8, 8a)", COMPARE_THEMSELVES)

    def member(self, x: Expr) -> None:
        what = "`in` on floats finds a nan by its bits, where CPython finds the same nan object only (SPEC.md 4.3 row 8a)"
        self.warn(x.line, x.col, what, COMPARE_THEMSELVES)

    def fractional(self, power: Expr) -> bool:
        """Whether a power may be a fraction."""
        if power.ty != TFloat() or isinstance(power.e, ToFloat):
            return False
        f = self.folding.const_float(power)
        return f is None or f != float(math.floor(f))

    def power(self, line: int, col: int) -> None:
        self.warn(
            line,
            col,
            "a negative float to a fractional power is a nan, where CPython gives a complex number (SPEC.md 4.3 row 5)",
            "use math.sqrt() or math.pow(), which raise ValueError as CPython's do, or test the base first",
        )

    # -- expressions --

    def set_text(self, x: Expr, shown: list[Expr]) -> None:
        if any(str_set(y.ty) for y in shown):
            what = "a set of strs prints in an order that changes from run to run, as CPython's does"
            self.warn(x.line, x.col, what, f"print sorted(s); one order {NEEDS_A_SEED}", "str-set-order")

    def expr(self, x: Expr) -> None:
        match x.e:
            case Call(CBuiltin(made), args):
                self.builtin(x, made, args)
            case Call(CFunc(f), _) if f.module == "traceback" and f.name in TRACEBACK_TEXTS:
                what = "the traceback module's text has no caret lines and names files as the build does"
                there = "where CPython writes carets and the paths it ran (SPEC.md 8.1 item 4)"
                hint = "read a frame's name and line (extract_tb, tb_lineno), not the file's path or the whole text"
                self.warn(x.line, x.col, f"{what}, {there}", hint, f"traceback-text:{self.file}")
            case Format(values, _):
                self.set_text(x, values)
            case Arith("pow", a, b):
                base = self.folding.const_float(a)
                if a.ty == TFloat() and self.fractional(b) and (base is None or base < 0.0):
                    self.power(x.line, x.col)
            case Compare(op, a, _):
                self.compare(x, op, a.ty)
            case Chain(operands):
                first = operands[0].ty
                if not isinstance(first, TUnion) and float_container(first):
                    self.containers(x)
            case _:
                pass
        for y in children(x):
            self.expr(y)

    def compare(self, x: Expr, op: str, t: Ty) -> None:
        if float_container(t):
            self.containers(x)
        elif op in ("eq", "ne"):
            match t:
                case TDict(_, v):
                    differs = holds_float(v)
                case _:
                    differs = self.is_tuple_class(t) and self.tuple_float(t)
            if differs:
                self.floats(x)
        elif op in ("lt", "le", "gt", "ge") and isinstance(t, TClass) and self.tuple_float(t):
            self.tuples(x.line, x.col)

    def builtin(self, x: Expr, b: Builtin, args: list[Expr]) -> None:
        match b.op:
            case "print" | "str" | "repr":
                self.set_text(x, args)
            case "hash" if b.of is not None:
                self.hash(x, b.of, args)
            case "contains" if len(args) == 2:
                match args[0].ty:
                    case TList(u) | TTupleOf(u):
                        differs = holds_float(u)
                    case TTuple(ts):
                        differs = any(holds_float(u) for u in ts)
                    case _:
                        differs = False
                if differs:
                    self.member(x)
            case "runtime" if b.form == "function" or b.form == "method":
                self.runtime(x, b, args)
            case _:
                pass

    def hash(self, x: Expr, t: Ty, args: list[Expr]) -> None:
        if has_str(t):
            what = "hash() of a str changes from run to run, as CPython's does"
            hint = f"do not keep or print the hash of a str; one value {NEEDS_A_SEED}"
            self.warn(x.line, x.col, what, hint, "str-hash")
        elif t == TFloat() and len(args) == 1 and self.folding.const_float(args[0]) is None:
            what = "hash() of a nan is made of its bits, where CPython hashes the object (SPEC.md 4.3 row 7)"
            self.warn(x.line, x.col, what, "test math.isnan(x) first")

    def runtime(self, x: Expr, b: Builtin, args: list[Expr]) -> None:
        if b.form == "function" and b.cpp in ("snakehead::math::sin", "snakehead::math::cos"):
            what = "math.sin and math.cos come from the platform's libm, which can be an ulp off CPython's results"
            self.warn(x.line, x.col, what, "compare the results with math.isclose(), not ==", f"math-ulp:{self.file}")
        elif b.cpp in SORTS:
            for y in args:
                match y.ty:
                    case TList(u) | TFunc(_, u) if self.tuple_float(u):
                        self.tuples(x.line, x.col)
                    case _:
                        pass
        elif b.cpp in SEARCHES and len(args) > 0:
            match args[0].ty:
                case TList(u) if holds_float(u):
                    self.floats(x)
                case _:
                    pass
        elif b.form == "function" and b.cpp == "snakehead::py_contains" and len(args) == 2:
            # (x in t of a fixed tuple is a runtime call)
            match args[0].ty:
                case TTuple(ts) if any(holds_float(u) for u in ts):
                    self.member(x)
                case _:
                    pass

    # -- statements --

    def stmt(self, s: Stmt) -> None:
        match s.s:
            case AugLocal(v, "pow", x) if v.ty == TFloat() and self.fractional(x):
                self.power(s.line, s.col)
            case AugField(_, f, "pow", x) if f.ty == TFloat() and self.fractional(x):
                self.power(s.line, s.col)
            case AugIndex(o, _, "pow", x) if o.ty == TList(TFloat()) and self.fractional(x):
                self.power(s.line, s.col)
            case _:
                pass
        for y in stmt_exprs(s):
            self.expr(y)
        for b in sub_blocks(s):
            for t in b:
                self.stmt(t)

    # -- the program --

    def cycle(self, m: Module, at: tuple[int, int], name: str, shown: str) -> None:
        """The warning of a method once, under its own name: a generator method's or an Enum's method's function and the
        method itself are both on a cycle."""
        if is_made(name) or (m.name, at[0], at[1]) in self.warned:
            return
        self.warned[(m.name, at[0], at[1])] = True
        who = "this lambda" if name == "lambda" else shown
        how = "is on a cycle of calls (direct, through a function value or a method's dispatch)"
        what = f"{who} {how}: the depth at which RecursionError is raised differs from CPython's"
        self.warn(at[0], at[1], what, "keep the depth well below CPython's limit (1000), or make it a loop")

    def func(self, m: Module, f: Func, methods: dict[tuple[int, int], str]) -> None:
        at = (f.line, f.col)
        name = methods.get(at, f.name)
        if func_key(f) in self.effects.script_recursive:
            own = f.traceback_name is not None and name == f.name
            self.cycle(m, at, name, f.traceback_name if own and f.traceback_name is not None else name)
        if f.generator and f.index in self.cleanup:
            later = "when the collector reclaims it, or at the program's end"
            dropped = f"dropped unfinished, it is closed later than CPython closes it ({later})"
            how = "close it (g.close()) or run it to its end where it is dropped"
            what = f"generator {name} yields inside try/finally or with: {dropped}"
            self.warn(at[0], at[1], what, f"{how}; a for loop left early closes it")
        for s in f.body:
            self.stmt(s)

    def cls(self, m: Module, c: Cls) -> None:
        for me in c.methods:
            if meth_key(me) in self.effects.script_recursive:
                name = f"{c.name}.{me.name if me.traceback_name is None else me.traceback_name}"
                self.cycle(m, me.loc, name, name)
            for s in me.body:
                self.stmt(s)

    def method_names(self, m: Module) -> dict[tuple[int, int], str]:
        """The functions that implement a method, by the method's place: Class.method."""
        out: dict[tuple[int, int], str] = {}
        for c in m.classes:
            for me in c.methods:
                out[me.loc] = f"{c.name}.{me.name if me.traceback_name is None else me.traceback_name}"
        for e in m.enums:
            for name, f in e.methods:
                out[(f.line, f.col)] = f"{e.name}.{name}"
            if e.own_str is not None:
                out[(e.own_str.line, e.own_str.col)] = f"{e.name}.__str__"
            if e.own_repr is not None:
                out[(e.own_repr.line, e.own_repr.col)] = f"{e.name}.__repr__"
        return out

    def run(self) -> list[Difference]:
        for m in self.p.modules:
            if self.effects.is_library(m.name):
                continue  # its differences are SPEC.md 4.3's
            self.file = m.file if m.path == "" else m.path
            methods = self.method_names(m)
            for item in m.items:
                match item:
                    case Func():
                        self.func(m, item, methods)
                    case Cls():
                        self.cls(m, item)
                    case _:
                        pass
            for f in m.closures + m.method_closures:
                self.func(m, f, methods)
        return list(self.found)
