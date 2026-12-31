# SPDX-License-Identifier: MIT
"""What the ports of the whole-program analyses find on programs' HIR, as text: compiler/ocaml/tests/analyses/analyses.ml
writes the same with the compiler's, and tests/analyses_test.py compares.

    print_analyses.py LIST              lines "DOCUMENT OUTPUT": unset.py, levels.py, small.py, escape.py,
                                        cpp_shape.py, cpp_place.py, field_ranges.py
    print_analyses.py --instances LIST  only instances.py, and hashed_keys.py on what generic code is given as keys
    print_analyses.py --restrictions LIST  only restrictions.py, the C++ names of a generator's locals, may_differ.py, and
                                           hashed_keys.py on each dataclass
    print_analyses.py --claims LIST        allocations.py, claims.py: what each function's claims would say
    print_analyses.py --names LIST         lines "NAMES OUTPUT": names.py, on the names in a file"""

from __future__ import annotations

import sys
from collections.abc import Callable

from base.hostio import read_text, write_text
from base.json_value import parse
from hir.callgraph import func_id, func_key, meth_id, meth_key
from hir.hidden import hidden, holds_operand, is_hidden, is_made
from hir.hir import Cls, Const, Expr, Func, Meth, Module, Param, Program, Stmt, Var, children, stmt_exprs, sub_blocks
from hir.hir_json import read_document
from semantic import cpp_shape, unset
from semantic.allocations import Allocations, describe
from semantic.claims import Claims
from semantic.cpp_place import (
    ClassOrder,
    GeneratorOrder,
    Place,
    collect_vars,
    direct_gen,
    exit_takes_anys,
    exit_takes_three,
    gen_closes,
    has_yield,
    place_params,
    unique_generator_locals,
)
from semantic.cpp_shape import Shape
from semantic.effects import FOLDING, Effects
from semantic.escape import Escape
from semantic.field_ranges import FieldRanges, written_name
from semantic.hashed_keys import HashedClasses, HashedTypes
from semantic.instances import Instances
from semantic.levels import Levels
from semantic.may_differ import MayDiffer
from semantic.names import cpp, escape, join, reserved, type_cpp
from semantic.ranges import Range, Ranges, show_bound
from semantic.restrictions import PrivateNames, Restrictions
from semantic.small import Small
from semantic.unset import ProtocolReads, Unset
from syntax.pyast import SourceError

LEVELS = ["pure", "ordered", "heap"]


def flag(b: bool) -> str:
    return "1" if b else "0"


def number(i: int | None) -> str:
    return "-" if i is None else str(i)


def bounds(r: Range) -> str:
    return f"[{show_bound(r.lo)}, {show_bound(r.hi)}]"


def named(c: Cls) -> str:
    return f"{c.module}.{c.name}"


SPECIAL = {"inf": "infinity", "-inf": "-infinity", "nan": "nan"}  # as OCaml's %h


def ids(vs: list[Var]) -> str:
    return " ".join([str(v.id) for v in vs])


class CppPrinter:
    """cpp_shape.py's and cpp_place.py's answers."""

    def __init__(self, p: Program, shape: Shape) -> None:
        self.p = p
        self.shape = shape
        self.dynamic = {m.name: True for m in p.modules if m.dynamic}
        self.fields = FieldRanges(shape.effects)
        self.out: list[str] = []
        for at in sorted(self.fields.proven):
            kept = self.fields.proven[at]
            module, name, field = at
            self.out.append(f"field {module}.{name}.{field}: {bounds(kept.settled)}; {bounds(kept.held)}")
        for at in sorted(self.fields.counters):
            module, name, field = at
            self.out.append(f"counter {module}.{name}.{field}: {bounds(self.fields.counters[at])}")
        for at in sorted(self.fields.params):
            module, name, param = at
            stepped = " stepped" if at in self.fields.stepped else ""
            self.out.append(f"param {module}.{written_name(name)}({param}): {bounds(self.fields.params[at])}{stepped}")

    def expr(self, x: Expr, codes: list[str]) -> None:
        """Two hexadecimal digits: a bit for each answer."""
        q = self.shape
        first = [q.stable(x), q.needs_pre(x), q.value_needs_pre(x), cpp_shape.is_table(x)]
        second = [q.has_raising_call(x), cpp_shape.constant_init(x), cpp_shape.reads_self(x), cpp_shape.checked_in_place(x)]
        n = 0
        for b in first + second:
            n = 2 * n + (1 if b else 0)
        text = f" {n:02x}"
        i = cpp_shape.literal_int(x)
        if i is not None:
            text += f"={i}"
        special = cpp_shape.literal_special(x)
        if special != "":
            text += f"={SPECIAL[special]}"
        made = direct_gen(x)
        if made is not None:
            text += f"={made.func.name}/{len(made.args)}({','.join([str(k) for k in made.order])})"
        codes.append(text)
        for y in children(x):
            self.expr(y, codes)

    def block(self, body: list[Stmt]) -> None:
        for s in body:
            codes: list[str] = []
            for x in stmt_exprs(s):
                self.expr(x, codes)
            self.out.append(f"  {s.line}:{s.col}{''.join(codes)}")
            for b in sub_blocks(s):
                self.block(b)

    def places(self, key: str, params: list[Param], generator: bool, body: list[Stmt]) -> None:
        given = place_params(params, body)
        every = collect_vars(body)
        self.out.append(f"locals of {key}")
        self.out.append(f"  mentions {ids(every)}")
        self.out.append(f"  given {ids(given)}")
        place = Place(Ranges(FOLDING.ints), self.p.enums, given, generator, body, self.fields.whole())
        place.run()
        for i in sorted(place.decisions):
            kind, at = place.decisions[i]
            self.out.append(f"  {i} {kind} {at}")
        loops = " ".join([str(k) for k in sorted(place.raw_loops)])
        self.out.append(f"  raw {ids([v for v in every if v.raw])}; loops {loops}")

    def print(self) -> None:
        effects = self.shape.effects
        for f in effects.funcs:
            self.out.append(f"body of {func_key(f)}: suspends {flag(has_yield(f.body))} closes {flag(gen_closes(f))}")
            self.block(f.body)
        for m in effects.meths:
            three = flag(exit_takes_three(m, self.dynamic))
            self.out.append(f"body of {meth_key(m)}: anys {flag(exit_takes_anys(m, self.dynamic))} three {three}")
            self.block(m.body)
        for f in effects.funcs:
            self.places(func_key(f), f.params, f.generator, f.body)
        for m in effects.meths:
            self.places(meth_key(m), m.params, False, m.body)
        for mod in self.p.modules:
            order = GeneratorOrder([g for g in mod.funcs if g.generator])
            self.out.append(f"generators of {mod.name}: {lines_of(order.order)}; deferred {lines_of(order.deferred)}")
            classes = ClassOrder(mod.classes, self.p.classes)
            names = " ".join([c.name for c in classes.order])
            self.out.append(f"classes of {mod.name}: {names if classes.cycle is None else 'a cycle at ' + classes.cycle.name}")


def lines_of(fs: list[Func]) -> str:
    return " ".join([f"{f.name}:{f.line}" for f in fs])


class Printer:
    def __init__(self, p: Program) -> None:
        self.p = p
        self.out: list[str] = []

    def say(self, what: str, xs: list[str]) -> None:
        if len(xs) > 0:
            self.out.append(f"  {what}: {' '.join(xs)}")

    def one_class(self, u: Unset, c: Cls) -> None:
        table = f"table {flag(unset.has_table(c))} closed {flag(unset.closed(c))} sees {flag(u.construction_sees_self(c))}"
        root = u.order_root(c)
        order = f"root {'-' if root is None else named(root)} cap {u.order_cap(c)} size {unset.layout_size(c)}"
        self.out.append(f"class {named(c)}: complete {flag(u.complete(c))} {table} {order}")
        self.say("maybe unset", c.maybe_unset)
        self.say("late", u.late_fields(c))
        self.say("made", unset.init_order(c))
        self.say("above", [str(i) for i in unset.above_root_order(c)])
        self.say("vars", unset.vars_order(c))
        for k in unset.chain(c):
            for f in k.fields:
                places = f"{number(unset.layout_index(c, f.name))} {number(u.order_index(c, f.name))}"
                only = flag(unset.class_attribute_only(c, f.name))
                self.out.append(f"  .{f.name} {places} only {only} default {flag(unset.class_default(c, f.name) is not None)}")

    def fields(self, u: Unset, reads: ProtocolReads) -> None:
        for c in u.classes:
            self.one_class(u, c)
        self.out.extend(sorted([f"defaultable {named(self.p.classes[i])}.{n}" for i, n in u.defaultable]))
        self.out.extend(sorted([f"checked {module}.{name}.{n}" for module, name, n in reads.checked]))
        self.out.extend(sorted([f"exposed {named(self.p.classes[i])}.{n}" for i, n in reads.exposed]))

    def text(self) -> str:
        u = Unset(self.p)
        reads = u.run()
        self.fields(u, reads)
        effects = Effects(self.p)
        effects.run()
        levels = Levels(effects)
        levels.run()
        for k in sorted(levels.of):
            self.out.append(f"level {k} {LEVELS[levels.of[k]]}")
        small = Small(effects.recursive)
        for f in effects.funcs:
            self.out.append(f"small {func_key(f)} {number(small.func(f))}")
        for m in effects.meths:
            self.out.append(f"small {meth_key(m)} {number(small.meth(m))}")
        escape = Escape(effects)
        escape.run()
        for k in sorted(escape.keeps):
            self.out.append(f"keeps {k} {''.join([flag(b) for b in escape.keeps[k]])}")
        for r in escape.reports:
            self.out.append(f"object {r.module} {r.line}:{r.col} {r.name} {r.where}")
        for i in sorted(escape.frame_sites):
            self.out.append(f"frame {i}")
        cpp = CppPrinter(self.p, Shape(effects, levels))
        cpp.print()
        return "".join([f"{line}\n" for line in self.out + cpp.out])


def error_text(file: str, e: SourceError) -> str:
    return f"{file.split('/')[-1]}:{e.loc.line}:{e.loc.col} {e.text}"


def unmark(p: Program) -> None:
    for c in p.classes:
        c.hashed = False
        c.compared = False
        c.printed = False


def instances(p: Program) -> str:
    q = Instances(p)
    ends = "an end"
    try:
        q.check()
    except SourceError as e:
        ends = error_text(q.file, e)
    unmark(p)
    keys = "fine"
    types = HashedTypes(p)
    try:
        types.check()
    except SourceError as e:
        keys = error_text(types.file, e)
    marked = [named(c) for m in p.modules for c in m.classes if c.hashed]
    return f"{ends}\nkeys {keys}\nhashed: {' '.join(marked)}\n"


class Asked:
    """What restrictions.py says of each definition."""

    def __init__(self, p: Program) -> None:
        self.p = p
        Unset(p).run()
        effects = Effects(p)
        effects.run()
        levels = Levels(effects)
        levels.run()
        self.r = Restrictions(Shape(effects, levels))
        self.out: list[str] = []

    def ask(self, what: str, name: str, check: Callable[[], None]) -> None:
        said = "fine"
        try:
            check()
        except SourceError as e:
            said = f"{e.loc.line}:{e.loc.col} {e.text}"
        self.out.append(f"{what} {name}: {said}\n")

    def closure(self, f: Func) -> None:
        self.ask("closure", func_key(f), lambda: self.r.closure(f))

    def item(self, item: Func | Cls | Const) -> None:
        match item:
            case Const() as k:
                self.ask("const", k.name, lambda: self.r.const(k))
                self.ask("constant", k.name, lambda: self.r.constant_type(k))
            case Cls() as c:
                self.ask("class", named(c), lambda: self.r.cls(c))
            case Func() as f:
                self.ask("function", func_key(f), lambda: self.r.func(f))

    def module(self, m: Module) -> None:
        self.ask("names", m.name, lambda: self.r.names(m))
        self.ask("private names", m.name, lambda: PrivateNames(self.p, m).check())
        self.ask("value classes", m.name, lambda: self.r.value_classes(m.classes))
        for f in m.closures + m.method_closures:
            self.closure(f)
        for item in m.items:
            self.item(item)
        self.ask("None", m.name, lambda: self.r.none_values_of(m))

    def fields(self) -> None:
        """(The documents have the names made unique already.)"""
        for f in self.r.effects.funcs:
            if f.generator:
                variables = [q.var for q in f.params] + collect_vars(f.body)
                for v in variables:
                    v.cpp_name = cpp(v.name)
                unique_generator_locals(self.p, f)
                self.out.append(f"fields {func_key(f)}: {' '.join([v.cpp_name for v in variables])}: fine\n")

    def text(self) -> str:
        self.fields()
        for m in self.p.modules:
            self.module(m)
        for w in MayDiffer(self.r.effects, FOLDING, {}).run():
            place = f"{w.file.split('/')[-1]}:{w.line}:{w.col}"
            self.out.append(f"warning {place} [{w.once}] {w.what}; {w.hint}: fine\n")
        self.hashed()
        return "".join(self.out)

    def hashed(self) -> None:
        """What hashing each dataclass by its fields asks of it and marks."""
        classes = [c for m in self.p.modules for c in m.classes]
        for c in classes:
            if c.dhash:
                unmark(self.p)
                c.hashed = True
                said = "fine"
                q = HashedClasses(self.p)
                try:
                    q.check()
                except SourceError as e:
                    said = error_text(q.file, e)
                hashed = " ".join([named(k) for k in classes if k.hashed])
                compared = " ".join([named(k) for k in classes if k.compared])
                printed = " ".join([named(k) for k in classes if k.printed])
                self.out.append(f"{named(c)}, hashed: {hashed}, compared: {compared}, printed: {printed}: {said}\n")


def restrictions(p: Program) -> str:
    try:
        return Asked(p).text()
    except SourceError as e:  # (of an analysis before them)
        return f"{e.loc.line}:{e.loc.col} {e.text}\n"


CLAIMED = 60  # of a big program not every function is claimed


class Claimed:
    """What allocations.py and claims.py find, and what each function's claims @noalloc and @noraise would say."""

    def __init__(self, p: Program) -> None:
        Unset(p).run()
        effects = Effects(p)
        effects.find()
        escape = Escape(effects)
        escape.run()
        # (the document has no ends of the places: no text of the source is quoted)
        self.allocations = Allocations(escape, lambda module, line, col: f"the expression on line {line}")
        self.allocations.run()
        self.claims = Claims(self.allocations)
        self.funcs = effects.funcs
        self.meths = effects.meths
        self.out: list[str] = []

    def ask(self, what: str, check: Callable[[], None]) -> None:
        said = "fine"
        try:
            check()
        except SourceError as e:
            said = error_text(self.claims.file, e)
        self.out.append(f"{what}: {said}\n")

    def allocates(self, id: str, key: str, steps: dict[str, bool]) -> None:
        a = self.allocations
        u = a.sites.get(id)
        why = "-" if u is None else f"{u.at[0]}:{u.at[1]} {describe(u)}"
        self.out.append(f"allocates {key}: step {flag(key in steps)} stop {flag(key in a.stopping)} {why}\n")

    def text(self) -> str:
        c = self.claims
        self.ask("claims", c.run)
        steps = self.allocations.steps
        self.allocations.find_stops()
        for f in self.funcs:
            self.allocates(func_id(f), func_key(f), steps)
            f.noalloc = None
            f.noraise = None
        for m in self.meths:
            self.allocates(meth_id(m), meth_key(m), steps)
            m.noalloc_at = None
            m.noraise_at = None
        for i, f in enumerate(self.funcs):
            if i % (1 + len(self.funcs) // CLAIMED) == 0:
                f.noalloc = (7, 1)
                f.noraise = (7, 1)
                self.each(func_key(f), [f], [])
                f.noalloc = None
                f.noraise = None
        for i, m in enumerate(self.meths):
            if i % (1 + len(self.meths) // CLAIMED) == 0:
                m.noalloc_at = (7, 1)
                m.noraise_at = (7, 1)
                self.each(meth_key(m), [], [m])
                m.noalloc_at = None
                m.noraise_at = None
        return "".join(self.out)

    def each(self, key: str, funcs: list[Func], meths: list[Meth]) -> None:
        c = self.claims
        self.ask(f"noalloc {key}", lambda: c.noalloc(funcs, meths))
        self.ask(f"noraise {key}", lambda: c.noraise(funcs, meths))
        self.ask(f"text {key}", lambda: c.noraise_texts(self.funcs, self.meths))


def claims_of(p: Program) -> str:
    try:
        return Claimed(p).text()
    except SourceError as e:  # (of an analysis before them)
        return f"{e.loc.line}:{e.loc.col} {e.text}\n"


def names(ns: list[str]) -> str:
    """How each name is written in C++, alone and joined to the one after it, and what it says of itself."""
    hidden_types = {cpp(n): True for i, n in enumerate(ns) if i % 3 == 0}
    out: list[str] = []
    for i, a in enumerate(ns[:-1]):
        says = "".join([flag(b) for b in [is_hidden(a), is_made(a), holds_operand(a), reserved(a)]])
        out.append(f"{cpp(a)} {type_cpp(a, hidden_types)} {escape(a)} {hidden(a)} {join(a, ns[i + 1])} {says}\n")
    return "".join(out)


def main() -> None:
    sys.setrecursionlimit(100_000)
    args = sys.argv[1:]
    only = ""
    first = args[0] if len(args) == 2 else ""
    if first in ("--instances", "--restrictions", "--claims", "--names"):
        only = first
        args = args[1:]
    if len(args) != 1:
        print("usage: print_analyses.py [--instances | --restrictions | --claims | --names] LIST")
        sys.exit(2)
    for job in read_text(args[0]).splitlines():
        path, _, out = job.partition(" ")
        if only == "--names":
            write_text(out, names(read_text(path).splitlines()))
            continue
        p = read_document(parse(read_text(path))).program
        match only:
            case "--instances":
                text = instances(p)
            case "--restrictions":
                text = restrictions(p)
            case "--claims":
                text = claims_of(p)
            case _:
                text = Printer(p).text()
        write_text(out, text)


if __name__ == "__main__":
    main()
