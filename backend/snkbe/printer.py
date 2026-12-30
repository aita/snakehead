# SPDX-License-Identifier: MIT
"""MIR to its text form (docs/design/mir-syntax.md). `parser.py` reads it back to the same module.

A constant is written bare where the instruction or what it feeds gives its type, and with its
type (`add(1i64, 2)`) where nothing does. `given` is that rule, for the printer and the parser
alike.

Blocks are printed inside the one that dominates them: one with a single way in, from an `if` or a
`match`, in that branch; the others with a label, at the end of their dominator's body.
"""

from __future__ import annotations

from snkbe.cfg import Cfg
from snkbe.ir import (
    Block,
    FloatConst,
    Function,
    Global,
    Group,
    Init,
    Inst,
    IntConst,
    Module,
    Operand,
    Sig,
    Sym,
    Target,
    Text,
    Value,
    Zero,
    is_number,
    leaves,
    type_of,
)
from snkbe.layout import Array, DataLayout, Layout, MirError, Named, Struct, show_data_layout, show_layout
from snkbe.lexer import plain_name, quote, show_name
from snkbe.table import Arg, InstDef, Part, Table
from snkbe.ty import DATA, FNPTR, I8, PTR, Kind, Type, core_type, is_ptr, is_type, show_type

VERSION = "#![mir(1)]"
# a comparison's name: the instruction, and its predicate
COMPARISONS: dict[str, tuple[str, str]] = {"eq": ("icmp", "eq"), "ne": ("icmp", "ne")}
for pred in ["lt", "le", "gt", "ge"]:
    COMPARISONS[f"{pred}_s"] = ("icmp", f"s{pred}")
    COMPARISONS[f"{pred}_u"] = ("icmp", f"u{pred}")
    COMPARISONS[f"{pred}_f"] = ("fcmp", pred)
DEEPEST = 20  # no line is indented further


def given(arg: Arg, t: Type | None, data: DataLayout) -> Type | None:
    """The type a bare constant has as an operand of this kind; None: it has to be written."""
    match arg:
        case Arg.T:
            return t
        case Arg.SOURCE:
            return None
        case Arg.COND:
            return I8
        case Arg.PTR:
            return PTR
        case Arg.FNPTR:
            return FNPTR
        case Arg.INT:
            return Type(Kind.INT, data.ptrs[DATA])


def arg_kind(d: InstDef, i: int) -> Arg:
    """An operand's kind; those past the entry's own are an access chain's indexes."""
    return d.args[i] if i < len(d.args) else Arg.INT


def comparison(inst: Inst) -> str:
    if inst.pred in ["eq", "ne"]:
        return inst.pred
    return f"{inst.pred}_f" if inst.op == "fcmp" else f"{inst.pred[1:]}_{inst.pred[0]}"


def show_results(results: list[Type]) -> str:
    if not results:
        return ""
    if len(results) == 1:
        return " -> " + show_type(results[0])
    return " -> (" + ", ".join([show_type(t) for t in results]) + ")"


def show_sig(sig: Sig) -> str:
    return "fn(" + ", ".join([show_type(t) for t in sig.params]) + ")" + show_results(sig.results)


class Names:
    """Names that can be written: a module's or a function's own where they can, else new ones."""

    def __init__(self, names: list[str], other: str) -> None:
        self.other = other
        self.shown: dict[str, str] = {}
        taken: dict[str, bool] = {}
        for n in names:
            if plain_name(n):
                taken[n] = True
                self.shown[n] = show_name(n)
        k = 0
        for n in names:
            if n not in self.shown:
                while f"{other}{k}" in taken:
                    k += 1
                self.shown[n] = f"{other}{k}"
                k += 1

    def show(self, name: str) -> str:
        return self.shown[name] if name in self.shown else name


class Printer:
    def __init__(self, module: Module, table: Table) -> None:
        self.module = module
        self.table = table
        self.sigs: dict[str, Sig] = {}
        for f in module.functions:
            self.sigs[f.name] = f.sig()
        self.symbols = Names([g.name for g in module.globals] + [f.name for f in module.functions], "sym")
        self.values = Names([], "v")
        self.labels = Names([], "b")
        self.params: dict[str, list[Type]] = {}  # of the blocks of the function at hand

    def enter(self, fn: Function) -> None:
        """Before instructions of fn are shown."""
        names = [p.name for p in fn.params]
        self.params = {}
        for b in fn.blocks:
            names += [p.name for p in b.params]
            self.params[b.name] = [p.type for p in b.params]
            for inst in b.insts:
                names += [r.name for r in inst.results]
        self.values = Names(names, "v")
        self.labels = Names([b.name for b in fn.blocks], "b")

    # ---- operands

    def operand(self, o: Operand, known: Type | None) -> str:
        match o:
            case Value(name, _):
                return self.values.show(name)
            case Sym(name, _):
                return "&" + self.symbols.show(name)
            case IntConst(t, value):
                if is_ptr(t):
                    return "null" if is_type(known, t) else f"null::<{show_type(t)}>"
                return str(value) if is_type(known, t) else f"{value}{show_type(t)}"
            case FloatConst(t, x):
                return repr(x) if is_type(known, t) else f"{x!r}{show_type(t)}"

    def items(self, args: list[Operand], types: list[Type]) -> str:
        out: list[str] = []
        for i in range(len(args)):
            out.append(self.operand(args[i], types[i] if i < len(types) else None))
        return ", ".join(out)

    def target(self, t: Target) -> str:
        args = f"({self.items(t.args, self.params.get(t.block, []))})" if t.args else ""
        return f"br '{self.labels.show(t.block)}{args};"

    def value(self, v: Value) -> str:
        return f"{self.values.show(v.name)}: {show_type(v.type)}"

    # ---- instructions

    def shown(self, d: InstDef, inst: Inst) -> list[str]:
        """The operands, each with its type where nothing else gives it."""
        # T is known without a constant's help if it is written, or if another operand has it
        known: Type | None = inst.type if Part.TYPE in d.syntax else None
        for i in range(len(inst.args)):
            if arg_kind(d, i) == Arg.T and not is_number(inst.args[i]):
                known = inst.type
        params: list[Type] = []
        if Part.ARGS in d.syntax:
            sig = inst.sig if inst.sig is not None else self.sigs.get(inst.callee)
            params = sig.params if sig is not None else []
        out: list[str] = []
        for i in range(len(inst.args)):
            fixed = len(d.args)
            if Part.ARGS in d.syntax and i >= fixed:
                out.append(self.operand(inst.args[i], params[i - fixed] if i - fixed < len(params) else None))
                continue
            kind = arg_kind(d, i)
            out.append(self.operand(inst.args[i], given(kind, known, self.module.data)))
            if kind == Arg.T:
                known = inst.type
        return out

    def inst(self, fn: Function, inst: Inst) -> str:
        """Any but a branch, on one line (a branch of a report's: the start of one)."""
        d = self.table.get(inst.op)
        line = f" @{inst.line}" if inst.line else ""
        if inst.op == "ret":
            return "return" + (" " + self.items(inst.args, fn.results) if inst.args else "") + line
        if inst.op == "br":
            return self.target(inst.targets[0]).removesuffix(";") + line
        if inst.op == "brif":
            return f"if {self.operand(inst.args[0], I8)}{line}"
        if inst.op == "switch":
            return f"match {self.operand(inst.args[0], None)}{line}"
        if not d.args and not d.results and not d.syntax and d.op is None:
            return inst.op + line
        name = inst.op
        between = ""
        typed: list[bool] = [False for _ in inst.results]
        if d.op is not None:
            args = [self.operand(a, type_of(a)) for a in inst.args]  # (the generics give their types)
            words = [show_type(g) if isinstance(g, Type) else str(g) for g in inst.generics]
            between = f"::<{', '.join(words)}>" if words and not self.found(d, inst) else ""
        else:
            args = self.shown(d, inst)
        if d.preds:
            name = comparison(inst)
        elif inst.op == "call":
            name = f"call {self.symbols.show(inst.callee)}"
        elif inst.op == "call_indirect":
            assert inst.sig is not None
            name, between = "call_ptr", f"::<{show_sig(inst.sig)}>"
        if Part.LAYOUT in d.syntax:
            assert inst.layout is not None
            between = f"::<{show_layout(inst.layout)}>"
        if Part.CHAIN in d.syntax:
            args = [self.chain(inst, args)]
        if Part.TYPE in d.syntax:
            assert inst.type is not None
            if len(typed) == 1:
                typed[0] = True
            else:
                between = f"::<{show_type(inst.type)}>"
        if inst.align:
            args.append(f"align: {inst.align}")
        for word in inst.settings:
            args.append(f"{word}: {inst.settings[word]}")
        text = f"{name}{between}({', '.join(args)})"
        if inst.results:
            names: list[str] = []
            for i in range(len(inst.results)):
                names.append(self.value(inst.results[i]) if typed[i] else self.values.show(inst.results[i].name))
            text = f"{', '.join(names)} = {text}"
        return text + line

    def found(self, d: InstDef, inst: Inst) -> bool:
        """Whether an op's generics can be found from its operands."""
        assert d.op is not None
        have: list[str] = []
        for i in range(min(len(inst.args), len(d.op.params))):
            if d.op.params[i].type.kind == Kind.PARAM and not is_number(inst.args[i]):
                have.append(d.op.params[i].type.name)
        return all(b.name in have for b in d.op.bounds)

    def chain(self, inst: Inst, shown: list[str]) -> str:
        out = shown[0]
        k = 1
        for step in inst.path:
            if step == "":
                out += f"[{shown[k]}]"
                k += 1
            else:
                out += f".{show_name(step)}"
        return out

    # ---- functions

    def signature(self, fn: Function) -> str:
        params = ", ".join([self.value(p) for p in fn.params])
        return f"fn {self.symbols.show(fn.name)}({params}){show_results(fn.results)}"

    def attributes(self, name: str, others: list[str]) -> str:
        words = list(others)
        if not plain_name(name):
            words.append(f"symbol({quote(name.encode('utf-8'))})")
        return f"#[{', '.join(words)}]\n" if words else ""

    def function(self, fn: Function) -> str:
        self.enter(fn)
        head = self.attributes(fn.name, fn.attrs)
        conv = "" if fn.conv == "fast" else f'extern "{fn.conv.upper() if fn.conv == "c" else fn.conv}" '
        if not fn.blocks:
            inside = head.replace("\n", " ") + self.signature(fn)
            return f"{conv or 'extern '}{{ {inside}; }}\n"
        head += ("pub " if fn.linkage == "export" else "") + conv + self.signature(fn)
        return f"{head} {{\n{Body(self, fn).write()}}}\n"


class Body:
    """A function's blocks as nested text. The stack is its own: they nest deeper than Python calls."""

    def __init__(self, printer: Printer, fn: Function) -> None:
        self.p = printer
        self.fn = fn
        self.cfg = Cfg(fn)
        if len(self.cfg.order) != len(fn.blocks):
            raise MirError(f"{fn.name}: a block that nothing reaches has no place in the text")
        ways = [0] * len(fn.blocks)
        for i in range(len(fn.blocks)):
            for j in self.cfg.targets[i]:
                ways[j] += 1
        self.inline = [False] * len(fn.blocks)  # it is written in the one branch that goes there
        for i in range(1, len(fn.blocks)):
            if ways[i] == 1 and not fn.blocks[i].params:
                before = fn.blocks[self.cfg.preds[i][0]].insts[-1]
                # (a `br` alone would be read as an edge, and not as a block)
                bare = fn.blocks[i].insts[0].op == "br" and not self.cfg.children[i]
                self.inline[i] = before.op in ["brif", "switch"] and not bare
        self.labelled = [sorted([c for c in self.cfg.children[i] if not self.inline[c]]) for i in range(len(fn.blocks))]
        self.out: list[str] = []
        self.todo: list[tuple[str, int, int]] = []  # a line to write, or a block (-1: none), and its depth

    def write(self) -> str:
        self.todo = [("", 0, 1)]
        while self.todo:
            text, block, depth = self.todo.pop()
            if block < 0:
                self.line(text, depth)
            else:
                self.block(block, depth)
        return "".join(self.out)

    def line(self, text: str, depth: int) -> None:
        self.out.append("    " * min(depth, DEEPEST) + text + "\n")

    def edge(self, t: Target) -> str:
        """An edge that is no block of its own, or nothing."""
        return "" if self.inline[self.cfg.index[t.block]] else self.p.target(t)

    def block(self, i: int, depth: int) -> None:
        b = self.fn.blocks[i]
        for inst in b.insts[:-1]:
            self.line(self.p.inst(self.fn, inst) + ";", depth)
        last = b.insts[-1]
        after: list[tuple[str, int, int]] = []
        text = self.p.inst(self.fn, last)
        if last.op == "brif":
            self.arm(after, f"{text} ", last.targets[0], depth)
            other = last.targets[1]
            inner = self.cfg.index[other.block]
            if not self.inline[inner]:
                after.append((self.p.target(other), -1, depth))
            elif self.labelled[inner]:  # (its labelled bodies would be taken for this one's)
                after[-1] = (after[-1][0] + " else {", -1, depth)
                after += [("", inner, depth + 1), ("}", -1, depth)]
            else:
                after.append(("", inner, depth))
        elif last.op == "switch":
            self.line(text + " {", depth)
            for k in range(len(last.targets)):
                word = str(last.cases[k]) if k < len(last.cases) else "_"
                self.arm(after, f"{word} => ", last.targets[k], depth + 1)
            after.append(("}", -1, depth))
        else:
            self.line(text + ";", depth)
        for c in self.labelled[i]:
            inside = self.fn.blocks[c]
            params = f"({', '.join([self.p.value(v) for v in inside.params])})" if inside.params else ""
            after += [(f"'{self.p.labels.show(inside.name)}{params} {{", -1, depth), ("", c, depth + 1), ("}", -1, depth)]
        after.reverse()
        self.todo += after

    def arm(self, after: list[tuple[str, int, int]], head: str, t: Target, depth: int) -> None:
        edge = self.edge(t)
        if edge:
            after.append((f"{head}{{ {edge} }}", -1, depth))
        else:
            after += [(head + "{", -1, depth), ("", self.cfg.index[t.block], depth + 1), ("}", -1, depth)]


# ---- the rest of a module


def show_init(p: Printer, init: Init, lay: Layout) -> str:
    match init:
        case Text(data):
            return quote(data)
        case Zero():
            return "zero"
        case Group(items):
            if isinstance(lay, Named):
                fields: list[str] = []
                for s in p.module.structs:
                    if s.name == lay.name:
                        for i in range(min(len(items), len(s.fields))):
                            f = s.fields[i]
                            fields.append(f"{show_name(f.name)}: {show_init(p, items[i], f.layout)}")
                return "{ " + ", ".join(fields) + " }"
            inner = lay.element if isinstance(lay, Array) else lay
            return "[" + ", ".join([show_init(p, i, inner) for i in items]) + "]"
        case IntConst(t, _) | FloatConst(t, _) | Sym(_, t):
            return p.operand(init, t)


def show_global(p: Printer, g: Global) -> str:
    attrs = p.attributes(g.name, [] if g.space == DATA else [f"space({g.space})"]).replace("\n", " ")
    text = f"{'const' if g.const else 'static'} {p.symbols.show(g.name)}: {show_layout(g.layout)}"
    if g.linkage == "import":
        return f"extern {{ {attrs}{text}; }}"
    text = attrs + ("pub " if g.linkage == "export" else "") + text
    if g.init is None or isinstance(g.init, Zero):
        return text + ";"
    return f"{text} = {show_init(p, g.init, g.layout)};"


def show_struct(s: Struct) -> str:
    fields: list[str] = []
    for f in s.fields:
        at = "" if f.at is None else f"#[at({f.at})] "
        fields.append(f"{at}{show_name(f.name)}: {show_layout(f.layout)}")
    return f"struct {show_name(s.name)} {{ {', '.join(fields)} }}"


def show_lang_type(t: Type) -> str:
    name = t.lang.rsplit("::", 1)[1]
    return f"{'#[reference] ' if t.ref else ''}pub type {name}: {show_type(core_type(t))};"


def used_modules(m: Module, table: Table) -> list[str]:
    """The modules whose ops and types it names."""
    out = list(m.uses)

    def see(full: str) -> None:
        home = full.rsplit("::", 1)[0]
        if "::" in full and home != m.name and home not in out:
            out.append(home)

    def see_layout(lay: Layout) -> None:
        of = leaves(lay)
        if isinstance(of, Type):
            see(of.lang)

    for s in m.structs:
        for field in s.fields:
            see_layout(field.layout)
    for g in m.globals:
        see_layout(g.layout)
    for f in m.functions:
        for t in [p.type for p in f.params] + f.results:
            see(t.lang)
        for b in f.blocks:
            for v in b.params:
                see(v.type.lang)
            for inst in b.insts:
                see(inst.op)
                for v in inst.results:
                    see(v.type.lang)
                if inst.type is not None:
                    see(inst.type.lang)
                if inst.layout is not None:
                    see_layout(inst.layout)
                if inst.sig is not None:
                    for t in inst.sig.params + inst.sig.results:
                        see(t.lang)
                for x in inst.generics:
                    if isinstance(x, Type):
                        see(x.lang)
    return out


def show_module(m: Module, table: Table) -> str:
    out = [VERSION + "\n", show_data_layout(m.data) + "\n"]
    if m.name:
        out.append(f"module {m.name};\n")
    out += [f"use {name};\n" for name in used_modules(m, table)]
    if m.types:
        out.append("\n" + "".join([show_lang_type(t) + "\n" for t in m.types]))
    if m.structs:
        out.append("\n" + "".join([show_struct(s) + "\n" for s in m.structs]))
    p = Printer(m, table)
    if m.globals:
        out.append("\n" + "".join([show_global(p, g) + "\n" for g in m.globals]))
    for name in m.ops:
        op = table.get(name).op
        assert op is not None
        out.append("\n" + op.text + "\n")
    for f in m.functions:
        out.append("\n" + p.function(f))
    return "".join(out)
