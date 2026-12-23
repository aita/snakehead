# SPDX-License-Identifier: MIT
"""MIR to its text form. `parser.py` reads it back to the same module.

A constant is written bare where the instruction or what it feeds gives its type, and with its
type (`add i64 1, 2`) where nothing does. `given` is that rule, for the printer and the parser
alike.
"""

from __future__ import annotations

from snkbe.ir import (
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
)
from snkbe.layout import DataLayout, Struct, show_data_layout, show_layout
from snkbe.lexer import plain_name, quote
from snkbe.table import Arg, InstDef, Part, Table
from snkbe.ty import DATA, FNPTR, I8, PTR, Kind, Type, is_ptr, is_type, show_type

VERSION = "mir 0"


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


def show_symbol(name: str) -> str:
    return f"${name}" if plain_name(name) else "$" + quote(name.encode("utf-8"))


def show_float(x: float) -> str:
    return repr(x)


def show_operand(o: Operand, known: Type | None) -> str:
    match o:
        case Value(name, _):
            return f"%{name}"
        case Sym(name, _):
            return show_symbol(name)
        case IntConst(t, value):
            word = "null" if is_ptr(t) else str(value)
            return word if is_type(known, t) else f"{show_type(t)} {word}"
        case FloatConst(t, x):
            return show_float(x) if is_type(known, t) else f"{show_type(t)} {show_float(x)}"


def show_results(results: list[Type]) -> str:
    if not results:
        return ""
    if len(results) == 1:
        return " -> " + show_type(results[0])
    return " -> (" + ", ".join([show_type(t) for t in results]) + ")"


def show_sig(sig: Sig) -> str:
    return "(" + ", ".join([show_type(t) for t in sig.params]) + ")" + show_results(sig.results)


def show_value(v: Value) -> str:
    return f"{show_type(v.type)} %{v.name}"


class Printer:
    def __init__(self, module: Module, table: Table) -> None:
        self.module = module
        self.table = table
        self.sigs: dict[str, Sig] = {}
        for f in module.functions:
            self.sigs[f.name] = f.sig()

    def items(self, args: list[Operand], types: list[Type]) -> str:
        out: list[str] = []
        for i in range(len(args)):
            out.append(show_operand(args[i], types[i] if i < len(types) else None))
        return ", ".join(out)

    def target(self, fn: Function, t: Target) -> str:
        if not t.args:
            return f"@{t.block}"
        types: list[Type] = []
        for b in fn.blocks:
            if b.name == t.block:
                types = [p.type for p in b.params]
        return f"@{t.block}({self.items(t.args, types)})"

    def inst(self, fn: Function, inst: Inst) -> str:
        d = self.table.get(inst.op)
        # T is known without a constant's help if it is written, or if another operand has it
        known: Type | None = None
        if Part.TYPE in d.syntax:
            known = inst.type
        for i in range(len(inst.args)):
            if arg_kind(d, i) == Arg.T and not is_number(inst.args[i]):
                known = inst.type
        shown: list[str] = []
        for i in range(len(inst.args)):
            kind = arg_kind(d, i)
            shown.append(show_operand(inst.args[i], given(kind, known, self.module.data)))
            if kind == Arg.T:
                known = inst.type
        pieces: list[str] = []  # what commas separate
        prefix = ""  # what comes before the next piece
        k = 0
        for part in d.syntax:
            match part:
                case Part.TYPE:
                    assert inst.type is not None
                    prefix = show_type(inst.type) + " "
                case Part.PRED:
                    prefix = inst.pred + " "
                case Part.SIG:
                    assert inst.sig is not None
                    prefix = show_sig(inst.sig) + " "
                case Part.ARG:
                    pieces.append(prefix + shown[k])
                    prefix = ""
                    k += 1
                case Part.ALIGN:
                    pieces[-1] += f" align {inst.align}" if inst.align else ""
                case Part.LAYOUT:
                    assert inst.layout is not None
                    pieces.append(show_layout(inst.layout))
                case Part.CHAIN:
                    pieces.append(self.chain(inst, shown))
                case Part.CALLEE:
                    pieces.append(show_symbol(inst.callee))
                case Part.ARGS:
                    sig = inst.sig if inst.sig is not None else self.sigs.get(inst.callee)
                    params = sig.params if sig is not None else []
                    pieces[-1] += f"({self.items(inst.args[k:], params)})"
                case Part.LIST:
                    if inst.args:
                        pieces.append(self.items(inst.args, fn.results))
                case Part.TARGET:
                    pieces.append(self.target(fn, inst.targets[len(pieces) - k]))
                case Part.CASES:
                    cases: list[str] = []
                    for i in range(len(inst.cases)):
                        cases.append(f"{inst.cases[i]}: {self.target(fn, inst.targets[i])}")
                    pieces.append(f"[{', '.join(cases)}]")
                    pieces.append(self.target(fn, inst.targets[-1]))
        text = inst.op + (" " + ", ".join(pieces) if pieces else "")
        if inst.results:
            text = ", ".join([f"%{r.name}" for r in inst.results]) + " = " + text
        return text + (f" !{inst.line}" if inst.line else "")

    def chain(self, inst: Inst, shown: list[str]) -> str:
        out = shown[0]
        k = 1
        for step in inst.path:
            if step == "":
                out += f"[{shown[k]}]"
                k += 1
            else:
                out += f".{step}"
        return out

    def function(self, fn: Function) -> str:
        words = [fn.conv] + fn.attrs
        head = f"{fn.linkage} " if fn.linkage else ""
        if not fn.blocks:
            return f"{head}fn {show_symbol(fn.name)}{show_sig(fn.sig())} {' '.join(words)}\n"
        params = ", ".join([show_value(p) for p in fn.params])
        head += f"fn {show_symbol(fn.name)}({params}){show_results(fn.results)}"
        lines = [f"{head} {' '.join(words)} {{"]
        for b in fn.blocks:
            shown = ", ".join([show_value(p) for p in b.params])
            lines.append(f"@{b.name}({shown}):" if b.params else f"@{b.name}:")
            for inst in b.insts:
                lines.append("    " + self.inst(fn, inst))
        lines.append("}")
        return "\n".join(lines) + "\n"


def show_init(init: Init) -> str:
    match init:
        case Text(data):
            return quote(data)
        case Zero():
            return "zero"
        case Group(items):
            return "{ " + ", ".join([show_init(i) for i in items]) + " }"
        case IntConst(t, _) | FloatConst(t, _) | Sym(_, t):
            return show_operand(init, t)


def show_global(g: Global) -> str:
    head = f"{g.linkage} " if g.linkage else ""
    head += "const" if g.const else "global"
    head += "" if g.space == DATA else f"<{g.space}>"
    head += f" {show_symbol(g.name)} : {show_layout(g.layout)}"
    return head if g.init is None else f"{head} = {show_init(g.init)}"


def show_struct(s: Struct) -> str:
    fields: list[str] = []
    for f in s.fields:
        at = "" if f.at is None else f" at {f.at}"
        fields.append(f"{show_layout(f.layout)} {f.name}{at}")
    return f"struct {s.name} {{ {', '.join(fields)} }}"


def show_module(m: Module, table: Table) -> str:
    out = [VERSION + "\n", show_data_layout(m.data) + "\n"]
    if m.structs:
        out.append("\n" + "".join([show_struct(s) + "\n" for s in m.structs]))
    if m.globals:
        out.append("\n" + "".join([show_global(g) + "\n" for g in m.globals]))
    p = Printer(m, table)
    for f in m.functions:
        out.append("\n" + p.function(f))
    return "".join(out)
