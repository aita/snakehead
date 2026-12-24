# SPDX-License-Identifier: MIT
"""What the ports of the whole-program analyses find on programs' HIR, as text: compiler/tests/analyses/analyses.ml
writes the same with the compiler's, and tests/analyses_test.py compares.

    print_analyses.py LIST              lines "DOCUMENT OUTPUT": unset.py, levels.py, small.py, escape.py
    print_analyses.py --instances LIST  only instances.py"""

from __future__ import annotations

import sys

import unset
from callgraph import func_key, meth_key
from effects import Effects
from escape import Escape
from hir import Cls, Program
from hir_json import read_document
from hostio import read_text, write_text
from instances import Instances
from json_value import parse
from levels import Levels
from pyast import SourceError
from small import Small
from unset import ProtocolReads, Unset

LEVELS = ["pure", "ordered", "heap"]


def flag(b: bool) -> str:
    return "1" if b else "0"


def number(i: int | None) -> str:
    return "-" if i is None else str(i)


def named(c: Cls) -> str:
    return f"{c.module}.{c.name}"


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
        return "".join([f"{line}\n" for line in self.out])


def instances(p: Program) -> str:
    q = Instances(p)
    try:
        q.check()
        return "an end\n"
    except SourceError as e:
        return f"{q.file.split('/')[-1]}:{e.loc.line}:{e.loc.col} {e.text}\n"


def main() -> None:
    sys.setrecursionlimit(100_000)
    args = sys.argv[1:]
    only_instances = len(args) == 2 and args[0] == "--instances"
    if only_instances:
        args = args[1:]
    if len(args) != 1:
        print("usage: print_analyses.py [--instances] LIST")
        sys.exit(2)
    for job in read_text(args[0]).splitlines():
        path, _, out = job.partition(" ")
        p = read_document(parse(read_text(path))).program
        write_text(out, instances(p) if only_instances else Printer(p).text())


if __name__ == "__main__":
    main()
