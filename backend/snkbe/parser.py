# SPDX-License-Identifier: MIT
"""MIR's text form to a module.

Two passes over the words: the first reads every declaration and steps over the bodies, so a body
may name what comes later; the second reads the bodies. Inside a function a value is written above
its uses (the verifier asks the same of a module made in memory), so one pass knows every type.
"""

from __future__ import annotations

from dataclasses import dataclass

from snkbe.bits import f32_round, fits, wrap
from snkbe.ir import (
    ATTRIBUTES,
    CONVENTIONS,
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
    type_of,
)
from snkbe.layout import Array, DataLayout, Field, Layout, Leaf, MirError, Named, Struct
from snkbe.lexer import Tok, Token, lex
from snkbe.printer import arg_kind, given
from snkbe.table import Arg, Class, Part, Table
from snkbe.ty import DATA, FNPTR, I8, Kind, Type, is_float, ptr, show_type, type_named


@dataclass
class Raw:
    """An operand as written: `value` if it says its own type, else a constant's word."""

    value: Operand | None
    word: str
    line: int


class Parser:
    def __init__(self, text: str, table: Table) -> None:
        self.toks = lex(text)
        self.at = 0
        self.table = table
        self.module = Module(DataLayout(), [], [], [])
        self.symbols: dict[str, Type] = {}
        self.sigs: dict[str, Sig] = {}
        self.values: dict[str, Value] = {}
        self.blocks: dict[str, list[Value]] = {}

    # ---- words

    def fail(self, what: str) -> MirError:
        t = self.toks[self.at]
        return MirError(f"line {t.line}: {what}, not '{t.text}'")

    def peek(self, text: str) -> bool:
        t = self.toks[self.at]
        return t.text == text and (t.kind == Tok.PUNCT or t.kind == Tok.WORD)

    def eat(self, text: str) -> bool:
        if self.peek(text):
            self.at += 1
            return True
        return False

    def need(self, text: str) -> None:
        if not self.eat(text):
            raise self.fail(f"'{text}' is expected")

    def take(self, kind: Tok) -> str:
        t = self.toks[self.at]
        if t.kind != kind:
            raise self.fail(f"{kind.value} is expected")
        self.at += 1
        return t.text

    def number(self) -> int:
        word = self.toks[self.at].text
        if self.toks[self.at].kind != Tok.NUMBER:
            raise self.fail("a number is expected")
        n = whole(word)
        if n is None:
            raise self.fail("a whole number is expected")
        self.at += 1
        return n

    # ---- types and layouts

    def maybe_type(self) -> Type | None:
        t = self.toks[self.at]
        if t.kind != Tok.WORD:
            return None
        named = type_named(t.text)
        if named is None:
            return None
        self.at += 1
        if named.kind == Kind.PTR and self.peek("<"):
            return ptr(self.space())
        return named

    def space(self) -> str:
        if not self.eat("<"):
            return DATA
        name = self.take(Tok.WORD)
        self.need(">")
        return name

    def type(self) -> Type:
        t = self.maybe_type()
        if t is None:
            raise self.fail("a type is expected")
        return t

    def layout(self) -> Layout:
        if self.eat("["):
            count: int | None = None
            if self.toks[self.at].kind == Tok.NUMBER:
                count = self.number()
                self.need("x")
            element = self.layout()
            self.need("]")
            return Array(element, count)
        t = self.maybe_type()
        if t is not None:
            return Leaf(t)
        return Named(self.take(Tok.WORD))

    def types(self) -> list[Type]:
        """`(i64, i64)`"""
        out: list[Type] = []
        self.need("(")
        while not self.eat(")"):
            out.append(self.type())
            if not self.peek(")"):
                self.need(",")
        return out

    def results(self) -> list[Type]:
        if not self.eat("->"):
            return []
        return self.types() if self.peek("(") else [self.type()]

    def params(self) -> list[Value]:
        """`(i64 %n)`"""
        out: list[Value] = []
        self.need("(")
        while not self.eat(")"):
            t = self.type()
            out.append(Value(self.take(Tok.VALUE), t))
            if not self.peek(")"):
                self.need(",")
        return out

    # ---- declarations

    def parse(self) -> Module:
        if self.eat("mir"):
            if self.number() != 0:
                raise self.fail("the version this reads is 0")
        if self.eat("layout"):
            self.data_layout()
        bodies: list[tuple[Function, int]] = []
        inits: list[tuple[Global, int]] = []
        while self.toks[self.at].kind != Tok.END:
            if self.eat("struct"):
                self.module.structs.append(self.struct())
                continue
            linkage = "export" if self.eat("export") else "import" if self.eat("import") else ""
            if self.eat("fn"):
                fn = self.header(linkage)
                self.declare(fn.name, FNPTR)
                self.sigs[fn.name] = fn.sig()
                self.module.functions.append(fn)
                if linkage != "import":
                    bodies.append((fn, self.at))
                    self.skip()
            elif self.peek("global") or self.peek("const"):
                g = self.global_(linkage)
                self.declare(g.name, ptr(g.space))
                self.module.globals.append(g)
                if linkage != "import":
                    inits.append((g, self.at))
                    self.skip()
            else:
                raise self.fail("a declaration is expected")
        for g, start in inits:
            self.at = start
            g.init = self.init(g.layout)
        for fn, start in bodies:
            self.at = start
            self.body(fn)
        return self.module

    def declare(self, name: str, t: Type) -> None:
        if name in self.symbols:
            raise MirError(f"'${name}' is declared twice")
        self.symbols[name] = t

    def skip(self) -> None:
        """Past an initial value or a body: one word, or braces."""
        depth = 0
        while True:
            if self.toks[self.at].kind == Tok.END:
                raise self.fail("'}' is expected")
            depth += 1 if self.peek("{") else -1 if self.peek("}") else 0
            typed = depth == 0 and self.maybe_type() is not None
            if not typed:
                self.at += 1
                if depth == 0:
                    return

    def data_layout(self) -> None:
        d = self.module.data
        while True:
            if self.eat("unit"):
                self.need("=")
                d.unit = self.number()
            elif self.eat("endian"):
                self.need("=")
                d.endian = self.take(Tok.WORD)
                if d.endian not in ["little", "big"]:
                    raise MirError(f"'{d.endian}' is no byte order")
            elif self.eat("ptr"):
                space = self.space()
                self.need("=")
                d.ptrs[space] = self.number()
            elif self.eat("logical"):
                d.logical = True
            else:
                return

    def struct(self) -> Struct:
        s = Struct(self.take(Tok.WORD), [])
        self.need("{")
        while not self.eat("}"):
            lay = self.layout()
            f = Field(self.take(Tok.WORD), lay)
            if self.eat("at"):
                f.at = self.number()
            s.fields.append(f)
            if not self.peek("}"):
                self.need(",")
        return s

    def header(self, linkage: str) -> Function:
        name = self.take(Tok.SYMBOL)
        if linkage == "import":
            types = self.types()
            params = [Value(f"p{i}", types[i]) for i in range(len(types))]
        else:
            params = self.params()
        fn = Function(name, params, self.results(), [], linkage)
        for conv in CONVENTIONS:
            if self.eat(conv):
                fn.conv = conv
                break
        found = True
        while found:
            found = False
            for attr in ATTRIBUTES:
                if self.eat(attr):
                    fn.attrs.append(attr)
                    found = True
        return fn

    def global_(self, linkage: str) -> Global:
        const = self.eat("const")
        if not const:
            self.need("global")
        space = self.space()
        name = self.take(Tok.SYMBOL)
        self.need(":")
        g = Global(name, self.layout(), None, space, linkage, const)
        if linkage != "import":
            self.need("=")
        return g

    def init(self, lay: Layout) -> Init:
        if self.eat("zero"):
            return Zero()
        t = self.toks[self.at]
        if t.kind == Tok.STRING:
            self.at += 1
            return Text(t.data)
        if isinstance(lay, Leaf):
            value = self.settle(self.raw(), lay.type)
            assert not isinstance(value, Value), "no value is defined out of a function"
            return value
        out = Group([])
        self.need("{")
        fields: list[Field] = []
        if isinstance(lay, Named):
            for s in self.module.structs:
                if s.name == lay.name:
                    fields = s.fields
        while not self.eat("}"):
            k = len(out.items)
            if isinstance(lay, Array):
                out.items.append(self.init(lay.element))
            elif k < len(fields):
                out.items.append(self.init(fields[k].layout))
            else:
                raise self.fail("'}' is expected")
            if not self.peek("}"):
                self.need(",")
        return out

    # ---- operands

    def operand_next(self) -> bool:
        t = self.toks[self.at]
        if t.kind == Tok.WORD:
            return t.text == "null" or type_named(t.text) is not None
        return t.kind in [Tok.VALUE, Tok.SYMBOL, Tok.NUMBER]

    def raw(self) -> Raw:
        t = self.toks[self.at]
        if t.kind == Tok.VALUE:
            if t.text not in self.values:
                raise MirError(f"line {t.line}: %{t.text} is used above its definition, or has none")
            self.at += 1
            return Raw(self.values[t.text], "", t.line)
        if t.kind == Tok.SYMBOL:
            if t.text not in self.symbols:
                raise MirError(f"line {t.line}: ${t.text} is not declared")
            self.at += 1
            return Raw(Sym(t.text, self.symbols[t.text]), "", t.line)
        named = self.maybe_type()
        word = self.toks[self.at]
        if word.kind != Tok.NUMBER and not self.peek("null"):
            raise self.fail("an operand is expected")
        self.at += 1
        bare = Raw(None, word.text, word.line)
        return bare if named is None else Raw(self.settle(bare, named), "", word.line)

    def settle(self, raw: Raw, t: Type | None) -> Operand:
        """The operand, a bare constant being of type t."""
        if raw.value is not None:
            return raw.value
        if t is None:
            raise MirError(f"line {raw.line}: write the constant's type: `i32 {raw.word}`")
        if is_float(t):
            try:
                x = float(raw.word)
            except ValueError:
                raise MirError(f"line {raw.line}: '{raw.word}' is no {show_type(t)}") from None
            return FloatConst(t, f32_round(x) if t.bits == 32 else x)
        if t.kind == Kind.PTR and raw.word == "null":
            return IntConst(t, 0)
        n = whole(raw.word)
        if n is None or t.kind != Kind.INT or not fits(n, t.bits):
            raise MirError(f"line {raw.line}: '{raw.word}' is no {show_type(t)}")
        return IntConst(t, wrap(n, t.bits))

    def settle_all(self, raws: list[Raw], types: list[Type]) -> list[Operand]:
        out: list[Operand] = []
        for i in range(len(raws)):
            out.append(self.settle(raws[i], types[i] if i < len(types) else None))
        return out

    def raws(self) -> list[Raw]:
        """`(a, b)`"""
        out: list[Raw] = []
        self.need("(")
        while not self.eat(")"):
            out.append(self.raw())
            if not self.peek(")"):
                self.need(",")
        return out

    # ---- bodies

    def body(self, fn: Function) -> None:
        self.need("{")
        self.values = {}
        self.blocks = {}
        for p in fn.params:
            self.define(p)
        self.block_headers()
        while not self.eat("}"):
            name = self.take(Tok.BLOCK)
            if self.peek("("):
                self.params()
            self.need(":")
            for p in self.blocks[name]:
                self.define(p)
            b = Block(name, self.blocks[name], [])
            while self.toks[self.at].kind != Tok.BLOCK and not self.peek("}"):
                b.insts.append(self.inst(fn))
            fn.blocks.append(b)

    def define(self, v: Value) -> None:
        if v.name in self.values:
            raise MirError(f"line {self.toks[self.at].line}: %{v.name} is defined twice")
        self.values[v.name] = v

    def block_headers(self) -> None:
        """Every block's parameters, so a branch may go to a block below."""
        start = self.at
        while not self.peek("}"):
            t = self.toks[self.at]
            self.at += 1
            if t.kind == Tok.END:
                raise self.fail("'}' is expected")
            if t.kind != Tok.BLOCK:
                continue
            inside = self.at
            if self.peek("("):
                while not self.eat(")"):
                    if self.toks[self.at].kind == Tok.END:
                        raise self.fail("')' is expected")
                    self.at += 1
            if self.peek(":"):
                if t.text in self.blocks:
                    raise MirError(f"line {t.line}: @{t.text} is written twice")
                self.at = inside
                self.blocks[t.text] = self.params() if self.peek("(") else []
        self.at = start

    def target(self) -> Target:
        name = self.take(Tok.BLOCK)
        if name not in self.blocks:
            raise MirError(f"line {self.toks[self.at].line}: no block @{name}")
        raws = self.raws() if self.peek("(") else []
        return Target(name, self.settle_all(raws, [p.type for p in self.blocks[name]]))

    def inst(self, fn: Function) -> Inst:
        names: list[str] = []
        while self.toks[self.at].kind == Tok.VALUE:
            names.append(self.take(Tok.VALUE))
            if self.toks[self.at + 1].kind == Tok.VALUE:
                self.need(",")
        if names:
            self.need("=")
        line = self.toks[self.at].line
        inst = Inst(self.take(Tok.WORD))
        try:
            d = self.table.get(inst.op)
        except MirError as e:
            raise MirError(f"line {line}: {e}") from None
        raws: list[Raw] = []
        rest: list[Raw] = []
        rest_types: list[Type] = []
        first = True
        for part in d.syntax:
            if part in [Part.ARG, Part.LAYOUT, Part.CHAIN, Part.TARGET, Part.CASES, Part.CALLEE]:
                if not first:
                    self.need(",")
                first = False
            match part:
                case Part.TYPE:
                    inst.type = self.type()
                case Part.PRED:
                    inst.pred = self.take(Tok.WORD)
                case Part.SIG:
                    inst.sig = Sig(self.types(), self.results())
                case Part.ARG:
                    raws.append(self.raw())
                case Part.ALIGN:
                    if self.eat("align"):
                        inst.align = self.number()
                case Part.LAYOUT:
                    inst.layout = self.layout()
                case Part.CHAIN:
                    raws.append(self.raw())
                    self.chain(inst, raws)
                case Part.CALLEE:
                    inst.callee = self.take(Tok.SYMBOL)
                    if inst.callee not in self.sigs:
                        raise MirError(f"line {line}: ${inst.callee} is no function")
                case Part.ARGS:
                    rest = self.raws()
                    rest_types = self.sig_of(inst).params
                case Part.LIST:
                    if self.operand_next():
                        rest.append(self.raw())
                        while self.eat(","):
                            rest.append(self.raw())
                    rest_types = fn.results
                case Part.TARGET:
                    inst.targets.append(self.target())
                case Part.CASES:
                    self.need("[")
                    while not self.eat("]"):
                        inst.cases.append(self.number())
                        self.need(":")
                        inst.targets.append(self.target())
                        if not self.peek("]"):
                            self.need(",")
                    self.need(",")
                    inst.targets.append(self.target())
        # T: written, or an operand's
        for i in range(len(raws)):
            value = raws[i].value
            if inst.type is None and value is not None and arg_kind(d, i) == Arg.T:
                inst.type = type_of(value)
        if inst.type is None and d.of == Class.PTR:
            inst.type = ptr(DATA)
        for i in range(len(raws)):
            inst.args.append(
                self.settle(raws[i], given(arg_kind(d, i), inst.type, self.module.data))
            )
        inst.args.extend(self.settle_all(rest, rest_types))
        if d.of is not None and inst.type is None:
            raise MirError(f"line {line}: nothing gives the instruction's type")
        if inst.cases and inst.type is not None:
            inst.cases = [wrap(n, inst.type.bits) for n in inst.cases]
        if self.toks[self.at].kind == Tok.LINE:
            inst.line = int(self.take(Tok.LINE))
        types: list[Type] = []
        if inst.sig is not None or inst.callee != "":
            types = self.sig_of(inst).results
        for r in d.results:
            types.append(I8 if r == Arg.COND or inst.type is None else inst.type)
        if len(names) != len(types):
            raise MirError(f"line {line}: '{inst.op}' has {len(types)} results, not {len(names)}")
        for i in range(len(names)):
            v = Value(names[i], types[i])
            self.define(v)
            inst.results.append(v)
        return inst

    def sig_of(self, inst: Inst) -> Sig:
        """A call's: written, or its callee's."""
        return inst.sig if inst.sig is not None else self.sigs[inst.callee]

    def chain(self, inst: Inst, raws: list[Raw]) -> None:
        while True:
            if self.eat("["):
                raws.append(self.raw())
                self.need("]")
                inst.path.append("")
            elif self.eat("."):
                inst.path.extend(self.take(Tok.WORD).split("."))
            else:
                return


def whole(word: str) -> int | None:
    """A decimal or `0x` integer; made digit by digit with its sign, so the least i64 is one."""
    sign = -1 if word.startswith("-") else 1
    digits = word.removeprefix("-").lower()
    base = 10
    if digits.startswith("0x"):
        digits = digits[2:]
        base = 16
    n = 0
    for c in digits:
        k = "0123456789abcdef".find(c)
        if k < 0 or k >= base:
            return None
        n = n * base + sign * k
    return n if digits else None


def parse(text: str, table: Table) -> Module:
    return Parser(text, table).parse()
