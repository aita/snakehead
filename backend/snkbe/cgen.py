# SPDX-License-Identifier: MIT
"""MIR to C11: the portable back end, for any CPU with a C compiler.

Requires `legal` (by `native` here). A function is its blocks as labels, a value a variable, a
block's parameters variables the branches assign. What the C relies on beyond the standard: 8-bit
bytes, two's complement, an arithmetic `>>` of negative integers, IEEE floats evaluated in their
own type, and no contraction to fused operations (`-ffp-contract=off` where a compiler does it by
default). What MIR defines and C does not (wrapping, wide shifts, float to integer out of range,
stray pointer arithmetic, type punning) is written so that C defines it too.
"""

from __future__ import annotations

import math
from dataclasses import dataclass

from snkbe.bits import float_bits, unsigned_text
from snkbe.cfg import Cfg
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
    type_of,
)
from snkbe.layout import Array, Layout, MirError, Named
from snkbe.lexer import plain_name
from snkbe.expand import ERASE, EXPAND
from snkbe.lower import lowering
from snkbe.passes import run_passes
from snkbe.table import Table, layout_of
from snkbe.ty import CODE, DATA, Kind, Type, show_type


@dataclass
class COptions:
    prefix: str = ""  # of the exported names
    source: str = ""  # the front end's file, for `#line`


BINARY: dict[str, str] = {
    "add": "+", "sub": "-", "mul": "*", "and": "&", "or": "|", "xor": "^",
    "udiv": "/", "urem": "%", "fadd": "+", "fsub": "-", "fmul": "*", "fdiv": "/",
}  # fmt: skip
COMPARE: dict[str, str] = {"eq": "==", "ne": "!=", "lt": "<", "le": "<=", "gt": ">", "ge": ">="}
MATH: dict[str, str] = {
    "fabs": "fabs", "fsqrt": "sqrt", "ffloor": "floor", "fceil": "ceil", "ftrunc": "trunc",
    "fnearest": "nearbyint",
}  # fmt: skip
KNOWN = [
    "sdiv", "srem", "shl", "lshr", "ashr", "clz", "ctz", "popcnt", "fneg", "icmp", "fcmp", "select",
    "load", "store", "memcpy", "memmove", "memset", "slot", "addr", "ptradd", "add_ovf", "sub_ovf",
    "add_ovfu", "sub_ovfu", "sext", "zext", "trunc", "fext", "fround", "stof", "utof", "ftos",
    "ftou", "bitsf", "fbits", "ptoi", "itop", "call", "call_indirect", "br", "brif", "switch",
    "ret", "trap", "unreachable",
]  # fmt: skip

PRELUDE = """#include <float.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef void (*mir_fn)(void);

#if FLT_EVAL_METHOD != 0
#error "floats have to be evaluated in their own type"
#endif
#if defined(__GNUC__)
#define MIR_UNREACHABLE() __builtin_unreachable()
#define MIR_ATTRIBUTE(x) __attribute__((x))
#else
#define MIR_UNREACHABLE() abort()
#define MIR_ATTRIBUTE(x)
#endif
"""

# helpers, written into the file if it uses them
HELPERS: dict[str, str] = {
    "mir_clz": """static inline unsigned mir_clz(uint64_t x, unsigned bits) {
    unsigned n = 0;
    while (n < bits && !(x >> (bits - 1 - n) & 1)) n++;
    return n;
}
""",
    "mir_ctz": """static inline unsigned mir_ctz(uint64_t x, unsigned bits) {
    unsigned n = 0;
    while (n < bits && !(x >> n & 1)) n++;
    return n;
}
""",
    "mir_popcnt": """static inline unsigned mir_popcnt(uint64_t x) {
    unsigned n = 0;
    for (; x; x &= x - 1) n++;
    return n;
}
""",
    "mir_ftos": """static inline int64_t mir_ftos(double x, int bits) {
    double limit = ldexp(1.0, bits - 1);
    int64_t most = (int64_t)(UINT64_MAX >> (65 - bits));
    if (x != x) return 0;
    if (x >= limit) return most;
    if (x <= -limit) return -most - 1;
    return (int64_t)x;
}
""",
    "mir_ftou": """static inline uint64_t mir_ftou(double x, int bits) {
    if (!(x > 0.0)) return 0;
    if (x >= ldexp(1.0, bits)) return UINT64_MAX >> (64 - bits);
    return (uint64_t)x;
}
""",
}


def c_type(t: Type) -> str:
    if t.kind == Kind.PTR:
        return "mir_fn" if t.name == CODE else "void *"
    if t.kind == Kind.FLOAT:
        return "float" if t.bits == 32 else "double"
    return f"uint{t.bits}_t"


def signed(t: Type) -> str:
    return f"int{t.bits}_t"


def declare(t: Type, name: str) -> str:
    c = c_type(t)
    return c + name if c.endswith("*") else f"{c} {name}"


def parameters(params: list[str]) -> str:
    return ", ".join(params) if params else "void"


def mangle(name: str) -> str:
    """A symbol's name in C: its own, or with each odd character's code."""
    if plain_name(name):
        return name
    out = "mir_x"
    for c in name:
        out += c if plain_name(c) and c != "_" else f"_{ord(c):x}_"
    return out


class CWriter:
    def __init__(self, module: Module, table: Table, options: COptions) -> None:
        self.m = module
        self.table = table
        self.options = options
        self.layouts = module.layouts()
        self.helpers: dict[str, str] = {}
        self.structs: dict[str, str] = {}
        self.symbols: dict[str, str] = {}
        self.sigs: dict[str, Sig] = {}
        self.out: list[str] = []
        self.fn: Function | None = None
        self.after = ""  # the block written next, which a branch may fall into

    # ---- names

    def name(self, symbol: str, linkage: str, kind: str) -> str:
        if linkage == "import":
            return mangle(symbol)
        return (self.options.prefix if linkage else kind) + mangle(symbol)

    def result_type(self, sig: Sig) -> str:
        if not sig.results:
            return "void "
        if len(sig.results) == 1:
            return declare(sig.results[0], "")
        key = "mir_" + "_".join([show_type(t).replace("<", "_").replace(">", "") for t in sig.results])
        if key not in self.structs:
            fields = " ".join([declare(t, f"r{i};") for i, t in enumerate(sig.results)])
            self.structs[key] = f"struct {key} {{ {fields} }};\n"
        return f"struct {key} "

    def help(self, name: str) -> str:
        self.helpers[name] = HELPERS[name]
        return name

    def access(self, t: Type, store: bool) -> str:
        """The helper that reads or writes a scalar at any address, whatever is there."""
        name = "mir_" + ("store_" if store else "load_") + show_type(t).replace("<", "_").replace(">", "")
        if store:
            head = f"static inline void {name}(void *p, {declare(t, 'x')}) {{ memcpy(p, &x, sizeof x); }}"
        else:
            head = (
                f"static inline {declare(t, name)}(const void *p) "
                f"{{ {declare(t, 'x')}; memcpy(&x, p, sizeof x); return x; }}"
            )
        self.helpers[name] = head + "\n"
        return name

    # ---- operands

    def operand(self, o: Operand) -> str:
        match o:
            case Value(name, _):
                return f"v_{name}"
            case IntConst(t, n):
                if t.kind == Kind.PTR:
                    return "NULL"
                return f"UINT{t.bits}_C({unsigned_text(n, t.bits)})"
            case FloatConst(t, x):
                if math.isnan(x):
                    return "NAN" if t.bits == 32 else "(double)NAN"
                if math.isinf(x):
                    return "-INFINITY" if x < 0 else "INFINITY"
                return repr(x) + ("f" if t.bits == 32 else "")
            case Sym(name, t):
                return f"(mir_fn){self.symbols[name]}" if t.name == CODE else f"(void *)&{self.symbols[name]}"

    def as_signed(self, o: Operand) -> str:
        return f"({signed(type_of(o))}){self.operand(o)}"

    def offset(self, o: Operand) -> str:
        """A signed index or offset as the pointer-wide unsigned integer it adds."""
        return f"(uintptr_t)(intptr_t){self.as_signed(o)}"

    # ---- instructions

    def expression(self, inst: Inst, t: Type) -> str:
        a = self.operand(inst.args[0])
        b = self.operand(inst.args[1]) if len(inst.args) > 1 else ""
        c = c_type(t)
        narrow = t.kind == Kind.INT and t.bits < 32
        up = "(uint32_t)" if narrow else ""  # so that nothing is computed as a signed int
        count = f"({b} & {t.bits - 1})"
        match inst.op:
            case "add" | "sub" | "mul" | "and" | "or" | "xor" | "udiv" | "urem":
                text = f"{up}{a} {BINARY[inst.op]} {b}"
                return f"({c})({text})" if narrow else text
            case "fadd" | "fsub" | "fmul" | "fdiv":
                return f"{a} {BINARY[inst.op]} {b}"
            case "sdiv":
                return f"({c})({self.as_signed(inst.args[0])} / {self.as_signed(inst.args[1])})"
            case "srem":
                rest = f"{self.as_signed(inst.args[0])} % {self.as_signed(inst.args[1])}"
                return f"{self.as_signed(inst.args[1])} == -1 ? 0 : ({c})({rest})"
            case "shl":
                return f"({c})({up}{a} << {count})"
            case "lshr":
                return f"({c})({a} >> {count})"
            case "ashr":
                return f"({c})({self.as_signed(inst.args[0])} >> {count})"
            case "clz" | "ctz":
                return f"({c}){self.help('mir_' + inst.op)}({a}, {t.bits})"
            case "popcnt":
                return f"({c}){self.help('mir_popcnt')}({a})"
            case "fneg":
                return f"-{a}" if not a.startswith("-") else f"-({a})"
            case "fabs" | "fsqrt" | "ffloor" | "fceil" | "ftrunc" | "fnearest":
                return f"{MATH[inst.op]}{'f' if t.bits == 32 else ''}({a})"
            case "icmp" | "fcmp":
                return self.compare(inst, t, a, b)
            case "select":
                return f"{a} ? {b} : {self.operand(inst.args[2])}"
            case "load":
                return f"{self.access(t, False)}({a})"
            case "ptradd":
                return f"(void *)((uintptr_t){a} + {self.offset(inst.args[1])})"
            case "addr":
                return self.chain(inst, a)
            case _:
                return self.convert(inst, t, a)

    def compare(self, inst: Inst, t: Type, a: str, b: str) -> str:
        if t.kind == Kind.FLOAT or inst.pred in ["eq", "ne"]:
            return f"{a} {COMPARE[inst.pred]} {b}"
        op = COMPARE[inst.pred[1:]]
        if t.kind == Kind.PTR:
            return f"(uintptr_t){a} {op} (uintptr_t){b}"
        if inst.pred.startswith("s"):
            return f"{self.as_signed(inst.args[0])} {op} {self.as_signed(inst.args[1])}"
        return f"{a} {op} {b}"

    def convert(self, inst: Inst, t: Type, a: str) -> str:
        source = type_of(inst.args[0])
        c = c_type(t)
        match inst.op:
            case "sext":
                return f"({c}){self.as_signed(inst.args[0])}"
            case "zext" | "trunc" | "fext" | "fround" | "utof":
                return f"({c}){a}"
            case "stof":
                return f"({c}){self.as_signed(inst.args[0])}"
            case "ftos" | "ftou":
                return f"({c}){self.help('mir_' + inst.op)}({a}, {t.bits})"
            case "bitsf" | "fbits":
                name = f"mir_{inst.op}{t.bits}"
                self.helpers[name] = (
                    f"static inline {c} {name}({c_type(source)} x) "
                    f"{{ {c} y; memcpy(&y, &x, sizeof y); return y; }}\n"
                )
                return f"{name}({a})"
            case "ptoi":
                return f"({c})(uintptr_t){a}"
            case "itop":
                return f"({c})(uintptr_t){a}"
            case _:
                raise AssertionError(inst.op)

    def chain(self, inst: Inst, base: str) -> str:
        at = layout_of(inst)
        fixed = 0
        terms = [f"(uintptr_t){base}"]
        k = 1
        for step in inst.path:
            if step != "":
                fixed += self.layouts.offset(at, step)
                at = self.layouts.field(at, step).layout
                continue
            assert isinstance(at, Array)
            size = self.layouts.place(at.element).size
            index = inst.args[k]
            k += 1
            if isinstance(index, IntConst):
                fixed += index.value * size
            else:
                terms.append(f"{self.offset(index)} * {size}")
            at = at.element
        if fixed:
            terms.append(str(fixed) if fixed > 0 else f"(uintptr_t)INTPTR_C({fixed})")
        return f"(void *)({' + '.join(terms)})"

    def overflow(self, inst: Inst, t: Type) -> list[str]:
        a, b = self.operand(inst.args[0]), self.operand(inst.args[1])
        r, over = f"v_{inst.results[0].name}", f"v_{inst.results[1].name}"
        whole = Inst(inst.op[0:3], t, inst.args)
        lines = [f"{r} = {self.expression(whole, t)};"]
        top = t.bits - 1
        match inst.op:
            case "add_ovf":
                flag = f"(({a} ^ {r}) & ({b} ^ {r})) >> {top} & 1"
            case "sub_ovf":
                flag = f"(({a} ^ {b}) & ({a} ^ {r})) >> {top} & 1"
            case "add_ovfu":
                flag = f"{r} < {a}"
            case "sub_ovfu":
                flag = f"{a} < {b}"
            case "mul_ovf":
                x, y = self.as_signed(inst.args[0]), self.as_signed(inst.args[1])
                flag = f"(int64_t){x} * {y} != ({signed(t)}){r}"
            case _:
                flag = f"(uint64_t){a} * {b} != {r}"
        lines.append(f"{over} = {flag};")
        return lines

    def call(self, inst: Inst, sig: Sig, callee: str, args: list[Operand]) -> list[str]:
        text = f"{callee}({', '.join([self.operand(a) for a in args])})"
        if not inst.results:
            return [text + ";"]
        if len(inst.results) == 1:
            return [f"v_{inst.results[0].name} = {text};"]
        parts = [f"{self.result_type(sig)}r = {text};"]
        for i in range(len(inst.results)):
            parts.append(f"v_{inst.results[i].name} = r.r{i};")
        return ["{ " + " ".join(parts) + " }"]

    def inst(self, inst: Inst) -> list[str]:
        t = inst.type
        match inst.op:
            case "store":
                assert t is not None
                return [f"{self.access(t, True)}({self.operand(inst.args[1])}, {self.operand(inst.args[0])});"]
            case "memcpy" | "memmove" | "memset":
                args = [self.operand(x) for x in inst.args]
                return [f"if ({args[2]}) {inst.op}({', '.join(args)});"]
            case "call":
                return self.call(inst, self.sigs[inst.callee], self.symbols[inst.callee], inst.args)
            case "call_indirect":
                assert inst.sig is not None
                params = parameters([c_type(p) for p in inst.sig.params])
                cast = f"(({self.result_type(inst.sig)}(*)({params})){self.operand(inst.args[0])})"
                return self.call(inst, inst.sig, cast, inst.args[1:])
            case "slot":
                assert inst.layout is not None
                return []
            case "add_ovf" | "sub_ovf" | "mul_ovf" | "add_ovfu" | "sub_ovfu" | "mul_ovfu":
                assert t is not None
                return self.overflow(inst, t)
            case _:
                assert t is not None
                return [f"v_{inst.results[0].name} = {self.expression(inst, t)};"]

    # ---- control

    def moves(self, t: Target) -> list[str]:
        """The block's parameters from the arguments, all read before any is written."""
        assert self.fn is not None
        params: list[Value] = []
        for b in self.fn.blocks:
            if b.name == t.block:
                params = b.params
        pairs: list[tuple[Value, Operand]] = []
        for i in range(len(params)):
            a = t.args[i]
            if not isinstance(a, Value) or a.name != params[i].name:
                pairs.append((params[i], a))
        written: dict[str, bool] = {}
        crossed = False
        for p, a in pairs:
            crossed = crossed or (isinstance(a, Value) and a.name in written)
            written[p.name] = True
        if not crossed:
            return [f"v_{p.name} = {self.operand(a)};" for p, a in pairs]
        lines = [f"{declare(p.type, 't_' + p.name)} = {self.operand(a)};" for p, a in pairs]
        lines.extend([f"v_{p.name} = t_{p.name};" for p, _ in pairs])
        return ["{ " + " ".join(lines) + " }"]

    def edge(self, t: Target, last: bool) -> list[str]:
        """A branch; the last thing in its block, it may fall into the next one."""
        lines = self.moves(t)
        if not last or t.block != self.after:
            lines.append(f"goto L_{t.block};")
        return lines

    def end(self, inst: Inst) -> list[str]:
        match inst.op:
            case "br":
                return self.edge(inst.targets[0], True)
            case "brif":
                yes, no = inst.targets[0], inst.targets[1]
                c = self.operand(inst.args[0])
                if yes.block == self.after and not no.args:
                    return [f"if (!{c}) goto L_{no.block};"] + self.edge(yes, True)
                return [f"if ({c}) {{ {' '.join(self.edge(yes, False))} }}"] + self.edge(no, True)
            case "switch":
                lines = [f"switch ({self.operand(inst.args[0])}) {{"]
                assert inst.type is not None
                for i in range(len(inst.cases)):
                    n = self.operand(IntConst(inst.type, inst.cases[i]))
                    lines.append(f"case {n}: {' '.join(self.edge(inst.targets[i], False))}")
                lines.append(f"default: {' '.join(self.edge(inst.targets[-1], False))}")
                lines.append("}")
                return lines
            case "ret":
                values = [self.operand(a) for a in inst.args]
                if len(values) < 2:
                    return [f"return {values[0]};" if values else "return;"]
                assert self.fn is not None
                return [f"return ({self.result_type(self.fn.sig()).strip()}){{{', '.join(values)}}};"]
            case "trap":
                return ["abort();"]
            case _:
                return ["MIR_UNREACHABLE();"]

    # ---- declarations

    def head(self, f: Function, names: bool) -> str:
        params = [declare(p.type, f"v_{p.name}" if names else "").strip() for p in f.params]
        text = f"{self.result_type(f.sig())}{self.symbols[f.name]}({parameters(params)})"
        marks = "".join([f"MIR_ATTRIBUTE({a}) " for a in f.attrs if a in ["noinline", "cold"]])
        return ("extern " if not f.blocks else "" if f.linkage else "static ") + marks + text

    def function(self, f: Function) -> None:
        self.fn = f
        cfg = Cfg(f)
        out = self.out
        out.append(f"\n{self.head(f, True)} {{\n")
        # every variable at the top: a `goto` may not enter a block past its declarations
        by_type: dict[str, list[str]] = {}
        order = [i for i in range(len(f.blocks)) if cfg.rank[i] >= 0]
        for i in order:
            b = f.blocks[i]
            made = list(b.params)
            for inst in b.insts:
                if inst.op == "slot" and inst.layout is not None:
                    p = self.layouts.place(inst.layout)
                    name = inst.results[0].name
                    out.append(f"    _Alignas({p.align}) unsigned char s_{name}[{max(p.size, 1)}];\n")
                    out.append(f"    void *const v_{name} = s_{name};\n")
                else:
                    made.extend(inst.results)
            for v in made:
                star = "*" if c_type(v.type).endswith("*") else ""
                kind = c_type(v.type).removesuffix(" *")
                by_type.setdefault(kind, []).append(f"{star}v_{v.name}")
        for kind in sorted(by_type):
            out.append(f"    {kind} {', '.join(by_type[kind])};\n")
        reached: dict[str, bool] = {}
        for i in order:
            for t in f.blocks[i].insts[-1].targets:
                reached[t.block] = True
        for k in range(len(order)):
            b = f.blocks[order[k]]
            self.after = f.blocks[order[k + 1]].name if k + 1 < len(order) else ""
            if b.name in reached:
                out.append(f"L_{b.name}:;\n")
            for i in range(len(b.insts)):
                inst = b.insts[i]
                if inst.line and self.options.source:
                    out.append(f'#line {inst.line} "{self.options.source}"\n')
                lines = self.end(inst) if i == len(b.insts) - 1 else self.inst(inst)
                for line in lines:
                    out.append(f"    {line}\n")
        out.append("}\n")

    def global_type(self, g: Global) -> tuple[str, str]:
        """A global's C type, and its value: runs of bytes, and the addresses between them."""
        size = self.layouts.place(g.layout).size
        image = bytearray(size)
        links: dict[int, Sym] = {}
        assert g.init is not None
        self.fill(image, links, 0, g.init, g.layout)
        fields: list[str] = []
        values: list[str] = []
        at = 0
        for stop in sorted(links) + [size]:
            if stop > at:
                fields.append(f"unsigned char b{at}[{stop - at}];")
                values.append("{" + ", ".join([str(x) for x in image[at:stop]]) + "}")
            if stop in links:
                s = links[stop]
                fields.append(declare(s.type, f"p{stop};"))
                values.append(self.operand(s))
                at = stop + self.layouts.data.size(s.type)
        return f"struct {{ {' '.join(fields)} }}", "{" + ", ".join(values) + "}"

    def fill(self, out: bytearray, links: dict[int, Sym], at: int, init: Init, lay: Layout) -> None:
        match init:
            case Zero():
                pass
            case Text(data):
                out[at : at + len(data)] = data
            case Group(items):
                for i in range(len(items)):
                    if isinstance(lay, Array):
                        size = self.layouts.place(lay.element).size
                        self.fill(out, links, at + i * size, items[i], lay.element)
                    elif isinstance(lay, Named):
                        f = self.layouts.structs[lay.name].fields[i]
                        self.fill(out, links, at + self.layouts.offset(lay, f.name), items[i], f.layout)
            case Sym():
                links[at] = init
            case IntConst(t, n):
                self.put(out, at, n, t)
            case FloatConst(t, x):
                self.put(out, at, float_bits(x, t.bits), t)

    def put(self, out: bytearray, at: int, n: int, t: Type) -> None:
        for i in range(self.layouts.data.size(t)):
            out[at + i] = (n >> (8 * i)) & 0xFF

    def write(self) -> str:
        m = self.m
        if m.data.unit != 8 or m.data.endian != "little" or m.data.ptrs[DATA] != m.data.ptrs[CODE]:
            raise MirError("the C back end takes 8-bit bytes, little-endian, pointers of one size")
        for space in m.data.ptrs:
            if space not in [DATA, CODE]:
                raise MirError(f"the C back end has no address space '{space}'")
        for g in m.globals:
            self.symbols[g.name] = self.name(g.name, g.linkage, "g_")
        for f in m.functions:
            self.symbols[f.name] = self.name(f.name, f.linkage, "f_")
            self.sigs[f.name] = f.sig()
        # the types a global's value may refer to come first, then the values
        heads: list[str] = [self.head(f, False) + ";\n" for f in m.functions]
        types: list[str] = []
        values: list[str] = []
        for g in m.globals:
            name = self.symbols[g.name]
            if g.init is None:
                types.append(f"extern unsigned char {name}[];\n")
                continue
            p = self.layouts.place(g.layout)
            kind, value = self.global_type(g)
            head = ("" if g.linkage else "static ") + ("const " if g.const else "")
            types.append(f"typedef {kind} t_{mangle(g.name)};\n")
            head += f"_Alignas({p.align}) t_{mangle(g.name)} {name}"
            types.append(f"{'extern ' if g.linkage else ''}{head};\n")
            types.append(f"_Static_assert(sizeof {name} == {p.size}, \"a layout C has otherwise\");\n")
            zero = isinstance(g.init, Zero)
            values.append(f"{head};\n" if zero else f"{head} = {value};\n")
        for f in m.functions:
            if f.blocks:
                self.function(f)
        size = m.data.ptrs[DATA] // 8
        check = f'_Static_assert(sizeof(void *) == {size}, "the MIR was made for another pointer size");\n'
        helpers = [self.helpers[k] for k in sorted(self.helpers)]
        structs = list(self.structs.values())
        parts = [PRELUDE, check] + structs + helpers + ["\n"] + heads + ["\n"]
        parts += types + values + self.out
        return "".join(parts)


def native(inst: Inst) -> bool:
    """Every core instruction but the 64-bit products' overflow, which has no wider type here."""
    if inst.op in ["mul_ovf", "mul_ovfu"]:
        return inst.type is not None and inst.type.bits < 64
    return inst.op in BINARY or inst.op in MATH or inst.op in KNOWN


def write_c(module: Module, table: Table, options: COptions | None = None, check: bool = False) -> str:
    """Lowers the module in place, then writes it."""
    run_passes(module, table, [EXPAND, ERASE, lowering(native)], check)
    return CWriter(module, table, options if options is not None else COptions()).write()
