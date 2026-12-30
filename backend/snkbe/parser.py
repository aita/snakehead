# SPDX-License-Identifier: MIT
"""MIR's text form to a module (docs/design/mir-syntax.md).

Two passes over the words: the first reads every declaration and steps over the bodies, so a body
may name what comes later; the second reads the bodies. Inside a function a value is written above
its uses (the verifier asks the same of a module made in memory), so one pass knows every type.

The text nests blocks and the module does not: a branch of an `if` or a `match` that has no label
becomes a block with a name of its own, and one that is only a `br` is an edge. The walk keeps its
own stack, since a program's blocks nest deeper than Python calls.
"""

from __future__ import annotations

from dataclasses import dataclass, replace

from snkbe import bits
from snkbe.bits import f32_round, fits, wrap
from snkbe.ir import (
    ATTRIBUTES,
    CONVENTIONS,
    Block,
    Copier,
    FloatConst,
    Function,
    Generic,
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
from snkbe.lexer import RESERVED, Tok, Token, lex
from snkbe.printer import COMPARISONS, arg_kind, given
from snkbe.table import (
    FLAGS,
    Arg,
    Bound,
    Class,
    Effect,
    Effects,
    InstDef,
    Op,
    Part,
    Table,
    bind,
    effect_word,
    effects_of,
    in_class,
)
from snkbe.verify import Verifier
from snkbe.ty import DATA, FNPTR, I8, INTS, FLOATS, PTR, Kind, Type, is_float, is_int, ptr, show_type, type_named

CLASSES: dict[str, Class] = {"Int": Class.INT, "Float": Class.FLOAT, "Ptr": Class.PTR, "Scalar": Class.SCALAR}


@dataclass
class Raw:
    """An operand as written: `value` if it says its own type, else a constant's word."""

    value: Operand | None
    word: str
    line: int


@dataclass
class Attr:
    name: str
    args: list[str]  # `reads(heap)`, `symbol("a b")`
    text: bytes = b""


@dataclass
class Open:
    """A brace that is open: what its body is, and whose."""

    kind: str  # "body", "then", "else", "match" or "case"
    inst: Inst | None  # the branch it belongs to
    at: int  # ... and which of its targets it is


class Parser:
    def __init__(self, toks: list[Token], text: str, table: Table) -> None:
        self.toks = toks
        self.text = text
        self.at = 0
        self.table = table
        self.module = Module(DataLayout(), [], [], [])
        self.symbols: dict[str, Type] = {}
        self.linked: dict[str, str] = {}  # a name of the text: the linker's, where `symbol` gives another
        self.sigs: dict[str, Sig] = {}
        self.env: dict[str, Generic] = {}  # an op's generics, while its body is read
        self.number_types: dict[str, Type] = {}  # ... and the types of those that are numbers
        self.values: dict[str, Value] = {}
        self.blocks: dict[str, list[Value]] = {}
        self.taken: dict[str, bool] = {}  # the words of the body at hand: no name that is made up is one
        self.made = 0
        self.fn = Function("", [], [], [])
        self.implied = False  # the body may end without an exit: an op's
        self.into = Block("", [], [])  # the block at hand
        self.defined: list[Op] = []  # the ops of the module, to be checked when all of it was read

    # ---- words

    def fail(self, what: str) -> MirError:
        t = self.toks[self.at]
        return MirError(f"line {t.line}: {what}, not '{t.text}'")

    def peek(self, text: str, ahead: int = 0) -> bool:
        if self.at + ahead >= len(self.toks):
            return False
        t = self.toks[self.at + ahead]
        return t.text == text and (t.kind == Tok.PUNCT or (t.kind == Tok.WORD and not t.raw))

    def eat(self, text: str) -> bool:
        t = self.toks[self.at]
        if t.text != text or not (t.kind == Tok.PUNCT or (t.kind == Tok.WORD and not t.raw)):
            return False
        self.at += 1
        return True

    def need(self, text: str) -> None:
        if not self.eat(text):
            raise self.fail(f"'{text}' is expected")

    def take(self, kind: Tok) -> str:
        t = self.toks[self.at]
        if t.kind != kind:
            raise self.fail(f"{kind.value} is expected")
        self.at += 1
        return t.text

    def name(self) -> str:
        """A name that something is given."""
        t = self.toks[self.at]
        if t.kind == Tok.WORD and not t.raw and t.text in RESERVED:
            raise self.fail("a name is expected (`r#` makes one of a word of the syntax)")
        word = self.take(Tok.WORD)
        if "::" in word:
            raise MirError(f"line {t.line}: '{word}' is another module's name")
        return word

    def number(self) -> int:
        word = self.toks[self.at].text
        if self.toks[self.at].kind == Tok.WORD and word in self.env:
            bound = self.env[word]
            if isinstance(bound, int):
                self.at += 1
                return bound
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
        if t.kind != Tok.WORD or t.raw:
            return None
        named = self.type_of_word(t.text)
        if named is None:
            return None
        self.at += 1
        if named.kind == Kind.PTR and t.text == "ptr" and self.peek("<"):
            self.need("<")
            space = self.name()
            self.need(">")
            return ptr(space)
        return named

    def type_of_word(self, word: str) -> Type | None:
        if word in self.env:
            bound = self.env[word]
            return bound if isinstance(bound, Type) else None
        named = type_named(word)
        if named is not None:
            return named
        full = word if "::" in word else f"{self.module.name}::{word}"
        if full in self.table.types:
            self.see(full)
            return self.table.types[full]
        return None

    def see(self, full: str) -> None:
        """What another module gives is named by `use`."""
        home = full.rsplit("::", 1)[0]
        if home != self.module.name and home not in self.module.uses:
            raise self.fail(f"write `use {home};` for '{full}'")

    def type(self) -> Type:
        t = self.maybe_type()
        if t is None:
            raise self.fail("a type is expected")
        return t

    def layout(self) -> Layout:
        if self.eat("["):
            element = self.layout()
            self.need(";")
            count = None if self.eat("_") else self.number()
            self.need("]")
            return Array(element, count)
        t = self.maybe_type()
        if t is not None:
            return Leaf(t)
        return Named(self.name())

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
        """`(n: i64)`"""
        out: list[Value] = []
        self.need("(")
        while not self.eat(")"):
            name = self.name()
            self.need(":")
            out.append(Value(name, self.type()))
            if not self.peek(")"):
                self.need(",")
        return out

    # ---- declarations

    def attributes(self) -> list[Attr]:
        """`#[pure, reads(heap)]`"""
        out: list[Attr] = []
        while self.eat("#["):
            while not self.eat("]"):
                a = Attr(self.take(Tok.WORD), [])
                if self.eat("("):
                    while not self.eat(")"):
                        t = self.toks[self.at]
                        self.at += 1
                        a.args.append(t.text)
                        a.text = t.data
                        if t.kind not in [Tok.WORD, Tok.NUMBER, Tok.STRING]:
                            raise self.fail("an attribute's argument is a word, a number or a string")
                        if not self.peek(")"):
                            self.need(",")
                out.append(a)
                if not self.peek("]"):
                    self.need(",")
        return out

    def parse(self) -> Module:
        m = self.module
        while self.peek("#!["):
            self.whole_attribute()
        bodies: list[tuple[Function, int]] = []
        inits: list[tuple[Global, int]] = []
        while self.toks[self.at].kind != Tok.END:
            if self.eat("module"):
                m.name = self.take(Tok.WORD)
                self.need(";")
                continue
            if self.eat("use"):
                home = self.take(Tok.WORD)
                if home not in self.table.modules:
                    raise self.fail(f"no module '{home}' was read before")
                m.uses.append(home)
                self.need(";")
                continue
            attrs = self.attributes()
            start = self.at
            if self.eat("extern"):
                conv = self.convention()
                if self.peek("{"):
                    if attrs:
                        raise self.fail("an attribute is written before what it is of, inside the braces")
                    self.imports(conv)
                    continue
                self.need("fn")
                bodies.append(self.function("", conv, attrs))
                continue
            public = self.eat("pub")
            if self.eat("extern"):
                conv = self.convention()
                self.need("fn")
                bodies.append(self.function("export", conv, attrs))
            elif self.eat("fn"):
                bodies.append(self.function("export" if public else "", "fast", attrs))
            elif self.eat("op"):
                self.op(attrs, start)
            elif self.eat("type"):
                self.lang_type(attrs)
            elif self.eat("struct"):
                m.structs.append(self.struct())
            elif self.peek("static") or self.peek("const"):
                g = self.global_("export" if public else "", attrs)
                inits.append((g, self.at))
                while not self.eat(";"):
                    if self.toks[self.at].kind == Tok.END:
                        raise self.fail("';' is expected")
                    self.at += 1
            else:
                raise self.fail("a declaration is expected")
        if m.ops:
            self.table.modules[m.name] = m
        for op in self.defined:
            define(op, self.table)
        for g, start in inits:
            self.at = start
            g.init = self.init(g.layout) if self.eat("=") else Zero()
            self.need(";")
        for fn, start in bodies:
            self.at = start
            self.body(fn, self.toks[start:self.past(start)])
        if m.ops or m.types:
            # passes change a module in place: the ops keep one of their own
            kept = Copier().module(m)
            self.table.modules[m.name] = kept
            for op in self.defined:
                op.scope = kept
        return m

    def past(self, start: int) -> int:
        """Behind the brace that closes the one at `start`."""
        depth = 0
        at = start
        while True:
            t = self.toks[at]
            if t.kind == Tok.END:
                self.at = at
                raise self.fail("'}' is expected")
            if t.kind == Tok.PUNCT:
                depth += 1 if t.text == "{" else -1 if t.text == "}" else 0
            at += 1
            if depth == 0:
                return at

    def whole_attribute(self) -> None:
        self.need("#![")
        word = self.take(Tok.WORD)
        if word == "mir":
            self.need("(")
            if self.number() != 1:
                raise self.fail("the version this reads is 1")
            self.need(")")
        elif word == "layout":
            self.data_layout()
        else:
            raise self.fail(f"'{word}' is no attribute of a module")
        self.need("]")

    def data_layout(self) -> None:
        d = self.module.data
        self.need("(")
        while not self.eat(")"):
            word = self.take(Tok.WORD)
            if word == "logical":
                d.logical = True
            else:
                self.need("=")
                if word == "endian":
                    d.endian = self.toks[self.at].data.decode("utf-8")
                    self.take(Tok.STRING)
                    if d.endian not in ["little", "big"]:
                        raise MirError(f"'{d.endian}' is no byte order")
                elif word == "unit":
                    d.unit = self.number()
                else:
                    d.ptrs[DATA if word == "ptr" else word] = self.number()
            if not self.peek(")"):
                self.need(",")

    def convention(self) -> str:
        t = self.toks[self.at]
        if t.kind != Tok.STRING:
            return "fast"
        self.at += 1
        conv = t.data.decode("utf-8").lower()
        if conv not in CONVENTIONS:
            raise MirError(f"line {t.line}: no calling convention '{conv}'")
        return conv

    def declare(self, name: str, t: Type) -> None:
        if name in self.symbols:
            raise MirError(f"'{name}' is declared twice")
        self.symbols[name] = t

    def link_name(self, name: str, attrs: list[Attr]) -> str:
        """What the linker calls it: `name`, or what `#[symbol(..)]` says."""
        for a in attrs:
            if a.name == "symbol":
                linked = a.text.decode("utf-8")
                self.linked[name] = linked
                return linked
        return name

    def function(self, linkage: str, conv: str, attrs: list[Attr]) -> tuple[Function, int]:
        fn = self.header(linkage, conv, attrs)
        start = self.at
        if not self.peek("{"):
            raise self.fail("'{' is expected")
        self.at = self.past(start)
        return fn, start

    def header(self, linkage: str, conv: str, attrs: list[Attr]) -> Function:
        name = self.name()
        params = self.params()
        fn = Function(self.link_name(name, attrs), params, self.results(), [], linkage, conv)
        for a in attrs:
            word = f"{a.name}({', '.join(a.args)})" if a.args else a.name
            if a.name in ATTRIBUTES or (a.name != "symbol" and effect_word(word)):
                fn.attrs.append(word)
            elif a.name != "symbol":
                raise MirError(f"no attribute '{a.name}' of a function")
        self.declare(name, FNPTR)
        self.sigs[name] = fn.sig()
        self.module.functions.append(fn)
        return fn

    def imports(self, conv: str) -> None:
        """`{ fn f(a: i64) -> i64; static version: i32; }`"""
        self.need("{")
        while not self.eat("}"):
            attrs = self.attributes()
            if self.eat("fn"):
                self.header("import", conv, attrs)
            else:
                self.global_("import", attrs)
            self.need(";")

    def struct(self) -> Struct:
        s = Struct(self.name(), [])
        self.need("{")
        while not self.eat("}"):
            attrs = self.attributes()
            name = self.name()
            self.need(":")
            f = Field(name, self.layout())
            for a in attrs:
                n = whole(a.args[0]) if len(a.args) == 1 else None
                if a.name != "at" or n is None:
                    raise self.fail(f"no attribute '{a.name}' of a field")
                f.at = n
            s.fields.append(f)
            if not self.peek("}"):
                self.need(",")
        return s

    def global_(self, linkage: str, attrs: list[Attr]) -> Global:
        const = self.eat("const")
        if not const:
            self.need("static")
        space = DATA
        for a in attrs:
            if a.name == "space" and len(a.args) == 1:
                space = a.args[0]
            elif a.name != "symbol":
                raise MirError(f"no attribute '{a.name}' of a global")
        name = self.name()
        self.need(":")
        g = Global(self.link_name(name, attrs), self.layout(), None, space, linkage, const)
        self.declare(name, ptr(space))
        self.module.globals.append(g)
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
        if isinstance(lay, Array):
            self.need("[")
            while not self.eat("]"):
                out.items.append(self.init(lay.element))
                if not self.peek("]"):
                    self.need(",")
            return out
        fields: list[Field] = []
        for s in self.module.structs:
            if s.name == lay.name:
                fields = s.fields
        self.need("{")
        for f in fields:
            if self.name() != f.name:
                raise self.fail(f"the field '{f.name}' is expected")
            self.need(":")
            out.items.append(self.init(f.layout))
            if not self.peek("}"):
                self.need(",")
        self.need("}")
        return out

    # ---- what a module adds: types and ops

    def full(self, what: str) -> str:
        """The name of what the module defines, from outside."""
        name = self.name()
        if self.module.name == "":
            raise self.fail(f"a module that defines {what} has a name (`module x;`)")
        return f"{self.module.name}::{name}"

    def lang_type(self, attrs: list[Attr]) -> None:
        full = self.full("types")
        self.need(":")
        of = self.type()
        self.need(";")
        reference = any(a.name == "reference" for a in attrs)
        if of.lang or of.kind not in [Kind.INT, Kind.FLOAT, Kind.PTR] or (reference and of.kind != Kind.PTR):
            raise MirError(f"'{full}' cannot be made of {show_type(of)}")
        t = replace(of, lang=full, ref=reference)
        if self.table.types.get(full, t) != t:
            raise MirError(f"'{full}' is defined already, as another type")
        self.table.types[full] = t
        self.table.modules[self.module.name] = self.module
        self.module.types.append(t)

    def op(self, attrs: list[Attr], start: int) -> None:
        full = self.full("ops")
        if full in self.module.ops:
            raise MirError(f"'{full}' is defined twice")
        bounds: list[Bound] = []
        if self.eat("<"):
            while not self.eat(">"):
                const = self.eat("const")
                name = self.name()
                self.need(":")
                if const:
                    bounds.append(Bound(name, None, self.type()))
                else:
                    of = self.take(Tok.WORD)
                    if of not in CLASSES:
                        raise self.fail(f"'{of}' is no class of types")
                    bounds.append(Bound(name, CLASSES[of], None))
                    self.env[name] = Type(Kind.PARAM, 0, name)
                if not self.peek(">"):
                    self.need(",")
        params = self.params()
        results = self.results()
        self.env = {}
        first = self.at
        if not self.peek("{"):
            raise self.fail("'{' is expected")
        self.at = self.past(first)
        body = self.toks[first : self.at]
        # (from its attributes on)
        while start >= 2 and self.toks[start - 1].kind == Tok.PUNCT and self.toks[start - 1].text == "]":
            start -= 1
            while self.toks[start].text != "#[" or self.toks[start].kind != Tok.PUNCT:
                start -= 1
        text = self.text[self.toks[start].at : self.toks[self.at - 1].end]
        effects = Effects()
        commutes = False
        said = False
        for a in attrs:
            said = said or a.name != "commutes"
            if a.name == "commutes":
                commutes = True
            elif a.name == "reads":
                effects.reads += a.args
            elif a.name == "writes":
                effects.writes += a.args
            elif a.name in FLAGS:
                effects.flags.append(a.name)
            elif a.name != "pure":
                raise MirError(f"no attribute '{a.name}' of an op")
        op = Op(full, self.module.name, bounds, params, results, effects, commutes, text, body, self.module, said)
        op.symbols, op.linked, op.sigs = self.symbols, self.linked, self.sigs
        self.module.ops.append(full)
        self.defined.append(op)

    # ---- operands

    def raw(self) -> Raw:
        """An operand; one that is an instruction is added to the block, and is its result."""
        t = self.toks[self.at]
        if self.eat("&"):
            name = self.name()
            if name not in self.symbols:
                raise MirError(f"line {t.line}: '{name}' is not declared")
            return Raw(Sym(self.linked.get(name, name), self.symbols[name]), "", t.line)
        if t.kind == Tok.NUMBER:
            self.at += 1
            return self.typed_number(t)
        if self.peek("null"):
            self.at += 1
            if self.eat("::<"):
                named = self.type()
                self.need(">")
                return Raw(self.settle(Raw(None, "null", t.line), named), "", t.line)
            return Raw(None, "null", t.line)
        if t.kind != Tok.WORD:
            raise self.fail("an operand is expected")
        if self.peek("(", 1) or self.peek("::<", 1) or (self.peek("call") and not t.raw):
            inst = self.inst([], [], True)
            if len(inst.results) != 1:
                raise MirError(f"line {t.line}: '{inst.op}' has {len(inst.results)} results, and one is needed here")
            return Raw(inst.results[0], "", t.line)
        self.at += 1
        if t.text in self.values:
            return Raw(self.values[t.text], "", t.line)
        known = self.of_generic(t)
        if known is not None:
            return Raw(known, "", t.line)
        raise MirError(f"line {t.line}: {t.text} is used above its definition, or has none")

    def of_generic(self, t: Token) -> Operand | None:
        """`N`, `T::MIN`, `T::MAX` in an op's body."""
        name, _, what = t.text.partition("::")
        if name not in self.env:
            return None
        bound = self.env[name]
        if isinstance(bound, int):
            return IntConst(self.number_types[name], bound) if what == "" else None
        if is_int(bound) and what in ["MIN", "MAX", "BITS"]:
            n = bits.least(bound.bits) if what == "MIN" else bits.low_mask(bound.bits) if what == "MAX" else bound.bits
            return IntConst(bound, wrap(n, bound.bits))
        return None

    def typed_number(self, t: Token) -> Raw:
        """`0`, whose type is found where it is used, or `0i32`."""
        word = t.text
        hexadecimal = word.removeprefix("-").startswith("0x")
        for name in ["i8", "i16", "i32", "i64", "f32", "f64"]:
            if word.endswith(name) and not (hexadecimal and name[0] == "f"):
                named = type_named(name)
                bare = Raw(None, word[: -len(name)], t.line)
                return Raw(self.settle(bare, named), "", t.line)
        return Raw(None, word, t.line)

    def settle(self, raw: Raw, t: Type | None) -> Operand:
        """The operand, a bare constant being of type t."""
        if raw.value is not None:
            return raw.value
        if t is None:
            raise MirError(f"line {raw.line}: write the constant's type: `{raw.word}i32`")
        if is_float(t) and not t.lang:
            try:
                x = float(raw.word)
            except ValueError:
                raise MirError(f"line {raw.line}: '{raw.word}' is no {show_type(t)}") from None
            return FloatConst(t, f32_round(x) if t.bits == 32 else x)
        if t.kind == Kind.PTR and raw.word == "null":
            return IntConst(t, 0)
        n = whole(raw.word)
        if n is None or t.kind != Kind.INT or t.lang or not fits(n, t.bits):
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

    def body(self, fn: Function, words: list[Token]) -> None:
        """The body whose brace is next; `words` are all of its."""
        self.fn = fn
        self.values = {}
        self.blocks = {}
        self.taken = {}
        self.made = 0
        for t in words:
            if t.kind == Tok.WORD or t.kind == Tok.LABEL:
                self.taken[t.text] = True
        for p in fn.params:
            self.taken[p.name] = True
            self.define(p)
        self.labels()
        self.need("{")
        fn.blocks.append(Block(self.fresh("entry"), [], []))
        self.walk(fn)

    def fresh(self, hint: str) -> str:
        """A name that the body does not have."""
        name = hint
        while name in self.taken:
            self.made += 1
            name = f"{hint}{self.made}"
        self.taken[name] = True
        return name

    def define(self, v: Value) -> None:
        if v.name in self.values:
            raise MirError(f"line {self.toks[self.at - 1].line}: {v.name} is defined twice")
        self.values[v.name] = v

    def labels(self) -> None:
        """Every labelled body's parameters, so that a branch may go to one below."""
        start = self.at
        depth = 0
        while True:
            t = self.toks[self.at]
            if t.kind == Tok.END:
                raise self.fail("'}' is expected")
            self.at += 1
            if t.kind == Tok.PUNCT and t.text == "{":
                depth += 1
            elif t.kind == Tok.PUNCT and t.text == "}":
                depth -= 1
                if depth == 0:
                    break
            elif t.kind == Tok.LABEL:
                before = self.toks[self.at - 2]
                if before.kind == Tok.WORD and before.text == "br" and not before.raw:
                    continue
                if t.text in self.blocks:
                    raise MirError(f"line {t.line}: '{t.text} is written twice")
                self.blocks[t.text] = self.params() if self.peek("(") else []
        self.at = start

    def target(self) -> Target:
        """`br` has been read: `'head(a, b);`"""
        t = self.toks[self.at]
        name = self.take(Tok.LABEL)
        if name not in self.blocks:
            raise MirError(f"line {t.line}: no body '{name}")
        raws = self.raws() if self.peek("(") else []
        return Target(name, self.settle_all(raws, [p.type for p in self.blocks[name]]))

    def walk(self, fn: Function) -> None:
        """All blocks. `block` is the one being written; none after an exit, where only labelled
        bodies and the closing brace may follow."""
        opened: list[Open] = [Open("body", None, 0)]
        block: Block | None = fn.blocks[0]
        while opened:
            if block is None:
                if opened[-1].kind == "match":
                    block = self.case(opened)
                    continue
                if self.toks[self.at].kind == Tok.LABEL:
                    name = self.take(Tok.LABEL)
                    if self.peek("("):
                        self.params()
                    block = Block(name, self.blocks[name], [])
                    for p in block.params:
                        self.define(p)
                    fn.blocks.append(block)
                    self.need("{")
                    opened.append(Open("body", None, 0))
                    continue
                if not self.eat("}"):
                    raise self.fail("an exit is a body's last: a labelled body or '}' is expected")
                closed = opened.pop()
                if closed.kind == "then":
                    block = self.other(opened, closed)
                continue
            self.into = block
            t = self.toks[self.at]
            if self.eat("br"):
                block.insts.append(self.lined(Inst("br", targets=[self.target()])))
                block = None
            elif self.eat("return"):
                self.returns(fn, t.line)
                block = None
            elif self.peek("unreachable") or self.peek("trap"):
                block.insts.append(self.lined(Inst(self.take(Tok.WORD))))
                block = None
            elif self.eat("if"):
                inst = Inst("brif", None, [self.settle(self.raw(), I8)], targets=[Target("", []), Target("", [])])
                self.line_of(inst)
                block.insts.append(inst)
                self.need("{")
                block = self.branch(opened, Open("then", inst, 0))
            elif self.eat("match"):
                on = self.raw()
                if on.value is None:
                    raise MirError(f"line {t.line}: write the constant's type: `{on.word}i32`")
                inst = Inst("switch", type_of(on.value), [on.value])
                self.line_of(inst)
                block.insts.append(inst)
                self.need("{")
                opened.append(Open("match", inst, 0))
                block = None
            elif self.implied and self.peek("}"):  # (an op without results that ends by itself)
                block.insts.append(Inst("ret"))
                block = None
            else:
                if self.statement():
                    block = None

    def branch(self, opened: list[Open], one: Open) -> Block | None:
        """Its brace is open. An edge, if all of it is a `br`; else a block of its own."""
        opened.append(one)
        assert one.inst is not None
        if self.peek("br"):
            start = self.at
            made = len(self.into.insts)
            self.at += 1
            to = self.target()
            if len(self.into.insts) == made and self.eat(";") and self.peek("}"):
                one.inst.targets[one.at] = to
                return None
            # (it works something out first, or has labelled bodies of its own)
            for i in self.into.insts[made:]:
                for r in i.results:
                    del self.values[r.name]
            del self.into.insts[made:]
            self.at = start
        block = Block(self.fresh("b"), [], [])
        self.fn.blocks.append(block)
        one.inst.targets[one.at] = Target(block.name, [])
        return block

    def other(self, opened: list[Open], closed: Open) -> Block | None:
        """Behind an `if`'s first branch: `else { .. }`, or what follows is it."""
        assert closed.inst is not None
        if self.eat("else"):
            self.need("{")
            return self.branch(opened, Open("else", closed.inst, 1))
        if self.peek("br"):
            start = self.at
            made = len(self.into.insts)
            self.at += 1
            to = self.target()
            if len(self.into.insts) == made and self.eat(";"):
                closed.inst.targets[1] = to
                return None
            for i in self.into.insts[made:]:
                for r in i.results:
                    del self.values[r.name]
            del self.into.insts[made:]
            self.at = start
        block = Block(self.fresh("b"), [], [])
        self.fn.blocks.append(block)
        closed.inst.targets[1] = Target(block.name, [])
        return block

    def case(self, opened: list[Open]) -> Block | None:
        """The next case of a `match`, or its end."""
        inst = opened[-1].inst
        assert inst is not None and inst.type is not None
        if self.eat("}"):
            if len(inst.targets) != len(inst.cases) + 1:
                raise self.fail("a `match` ends with `_ => { .. }`")
            opened.pop()
            return None
        if len(inst.targets) > len(inst.cases):
            raise self.fail("'}' is expected behind `_ => { .. }`")
        if not self.eat("_"):
            inst.cases.append(wrap(self.number(), inst.type.bits))
        inst.targets.append(Target("", []))
        self.need("=>")
        self.need("{")
        return self.branch(opened, Open("case", inst, len(inst.targets) - 1))

    def line_of(self, inst: Inst) -> None:
        if self.toks[self.at].kind == Tok.LINE:
            inst.line = int(self.take(Tok.LINE))

    def lined(self, inst: Inst) -> Inst:
        self.line_of(inst)
        self.need(";")
        return inst

    def returns(self, fn: Function, line: int) -> None:
        raws: list[Raw] = []
        while not self.peek(";") and self.toks[self.at].kind != Tok.LINE:
            raws.append(self.raw())
            if not self.eat(","):
                break
        self.into.insts.append(self.lined(Inst("ret", None, self.settle_all(raws, fn.results))))

    def statement(self) -> bool:
        """An instruction and its names; True: it was the value of the op, and its end."""
        names: list[str] = []
        said: list[Type | None] = []
        if self.toks[self.at].kind == Tok.WORD and (self.peek("=", 1) or self.peek(",", 1) or self.peek(":", 1)):
            while True:
                names.append(self.name())
                said.append(self.type() if self.eat(":") else None)
                if not self.eat(","):
                    break
            self.need("=")
        start = self.toks[self.at]
        if self.implied and not names and self.peek("}", 1):
            return self.tail([self.raw()])
        if start.kind != Tok.WORD or (names and not (self.peek("(", 1) or self.peek("::<", 1) or self.peek("call"))):
            if not names and self.implied:
                return self.tail([self.raw()])
            raise self.fail("an instruction is expected")
        inst = self.inst(names, said, False)
        if self.implied and not names and self.peek("}"):
            return self.tail([Raw(r, "", start.line) for r in inst.results])
        if len(names) != len(inst.results):
            raise MirError(f"line {start.line}: '{inst.op}' has {len(inst.results)} results, not {len(names)}")
        self.need(";")
        return False

    def tail(self, values: list[Raw]) -> bool:
        if not self.peek("}"):
            raise self.fail("the value of an op is its last")
        self.into.insts.append(Inst("ret", None, self.settle_all(values, self.fn.results)))
        return True

    # ---- instructions

    def inst(self, names: list[str], said: list[Type | None], nested: bool) -> Inst:
        """One use of an instruction or an op, added to the block with those written inside it."""
        t = self.toks[self.at]
        word = self.take(Tok.WORD)
        line = t.line
        inst = Inst(word)
        if word in COMPARISONS:
            inst.op, inst.pred = COMPARISONS[word]
        elif word == "call_ptr":
            inst.op = "call_indirect"
        try:
            d = self.table.get(inst.op)
        except MirError as e:
            raise MirError(f"line {line}: {e}") from None
        if d.op is not None:
            self.at -= 1
            self.see(d.name)
            self.at += 1
        if d.effect == Effect.END:
            raise MirError(f"line {line}: '{word}' is no instruction of the text")
        if Part.CALLEE in d.syntax:
            name = self.name()
            if name not in self.sigs:
                raise MirError(f"line {line}: {name} is no function")
            inst.callee = self.linked.get(name, name)
            inst.sig = None
            sig: Sig | None = self.sigs[name]
        else:
            sig = None
        if self.eat("::<"):
            if Part.SIG in d.syntax:
                self.need("fn")
                inst.sig = Sig(self.types(), self.results())
                sig = inst.sig
            elif Part.LAYOUT in d.syntax:
                inst.layout = self.layout()
            elif d.op is not None:
                while True:
                    known = self.maybe_type()
                    inst.generics.append(known if known is not None else self.number())
                    if not self.eat(","):
                        break
            else:
                inst.type = self.type()
            self.need(">")
        raws: list[Raw] = []
        self.need("(")
        while not self.eat(")"):
            if self.toks[self.at].kind == Tok.WORD and self.peek(":", 1):
                self.setting(d, inst)
            else:
                raws.append(self.raw())
                if Part.CHAIN in d.syntax and len(raws) == 1:
                    self.chain(inst, raws)
            if not self.peek(")"):
                self.need(",")
        if d.op is not None:
            types = self.op_types(d.op, inst, raws, line)
        else:
            types = self.core_types(d, inst, raws, sig, said, line)
        self.line_of(inst)
        for i in range(len(types)):
            if i < len(said) and said[i] is not None and said[i] != types[i]:
                raise MirError(f"line {line}: {names[i]} is {show_type(types[i])}")
        # names that are missing are made up: of what is written inside another
        for i in range(len(types)):
            name = names[i] if i < len(names) else self.fresh("v")
            v = Value(name, types[i])
            if not names or i < len(names):
                self.define(v)
            inst.results.append(v)
        self.into.insts.append(inst)
        if not names and not nested and not self.implied:
            if types:
                raise MirError(f"line {line}: '{word}' has {len(types)} results, not 0")
        return inst

    def core_types(
        self, d: InstDef, inst: Inst, raws: list[Raw], sig: Sig | None, said: list[Type | None], line: int
    ) -> list[Type]:
        """Settles the operands and T; the types of the results."""
        fixed = len(d.args)
        if inst.op == "icmp" and inst.pred in ["eq", "ne"]:  # (of floats too)
            for r in raws:
                if r.value is not None and is_float(type_of(r.value)):
                    inst.op = "fcmp"
                    d = self.table.get("fcmp")
                    break
        for i in range(min(len(raws), fixed)):
            value = raws[i].value
            if inst.type is None and value is not None and arg_kind(d, i) == Arg.T:
                inst.type = type_of(value)
        if inst.type is None and d.results and d.results[0] == Arg.T and said:
            inst.type = said[0]
        if inst.type is None and d.of == Class.PTR:
            inst.type = ptr(DATA)
        for i in range(len(raws)):
            if sig is not None and i >= fixed:
                known = sig.params[i - fixed] if i - fixed < len(sig.params) else None
            else:
                known = given(arg_kind(d, i), inst.type, self.module.data)
            inst.args.append(self.settle(raws[i], known))
        if d.of is not None and inst.type is None:
            raise MirError(f"line {line}: nothing gives the instruction's type")
        types: list[Type] = []
        if sig is not None:
            types = list(sig.results)
        for r2 in d.results:
            types.append(I8 if r2 == Arg.COND or inst.type is None else inst.type)
        return types

    def op_types(self, op: Op, inst: Inst, raws: list[Raw], line: int) -> list[Type]:
        """The same of an op: its generics are written, or found from the operands."""
        env: dict[str, Generic] = {}
        for i in range(len(inst.generics)):
            if i < len(op.bounds):
                env[op.bounds[i].name] = inst.generics[i]
        for i in range(min(len(raws), len(op.params))):
            value = raws[i].value
            p = op.params[i].type
            if p.kind == Kind.PARAM and value is not None and p.name not in env:
                env[p.name] = type_of(value)
        inst.generics = []
        for b in op.bounds:
            if b.name not in env:
                raise MirError(f"line {line}: write what {b.name} is: `{op.name}::<..>`")
            inst.generics.append(env[b.name])
        for i in range(len(raws)):
            known = bind(op.params[i].type, env) if i < len(op.params) else None
            inst.args.append(self.settle(raws[i], known))
        return [bind(r, env) for r in op.results]

    def setting(self, d: InstDef, inst: Inst) -> None:
        """`align: 1`"""
        name = self.take(Tok.WORD)
        self.need(":")
        if name == "align" and Part.ALIGN in d.syntax:
            inst.align = self.number()
            return
        if name not in d.settings:
            raise self.fail(f"'{inst.op}' has no setting '{name}'")
        inst.settings[name] = self.take(Tok.WORD)

    def chain(self, inst: Inst, raws: list[Raw]) -> None:
        while True:
            if self.eat("["):
                raws.append(self.raw())
                self.need("]")
                inst.path.append("")
            elif self.eat("."):
                inst.path.append(self.name())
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
    """Reads a module. The ops and types it defines are known to the table from then on."""
    return Parser(lex(text), text, table).parse()


# ---- ops


def instance(op: Op, generics: list[Generic], table: Table) -> Function:
    """The op as a function, for this choice of its generics. What its module does not show is
    named as its module names it; `expand.py` brings that to where the op is used."""
    words = [show_type(g) if isinstance(g, Type) else str(g) for g in generics]
    name = f"{op.name}<{', '.join(words)}>" if words else op.name
    if name in op.made:
        return op.made[name]
    p = Parser(op.body, "", table)
    p.module = op.scope
    p.symbols, p.linked, p.sigs = op.symbols, op.linked, op.sigs
    for i in range(len(op.bounds)):
        b = op.bounds[i]
        p.env[b.name] = generics[i]
        if b.number is not None:
            p.number_types[b.name] = b.number
    p.implied = True
    fn = Function(name, [Value(v.name, bind(v.type, p.env)) for v in op.params], [bind(t, p.env) for t in op.results], [])
    p.body(fn, op.body)
    op.made[name] = fn
    return fn


def choices(op: Op) -> list[list[Generic]]:
    """Generics to check the body with: each type of a class, and a few numbers."""
    out: list[list[Generic]] = [[]]
    for b in op.bounds:
        some: list[Generic] = []
        if b.number is not None:
            some = [0, 1, 7]
        else:
            for t in INTS + FLOATS + [PTR]:
                if b.of is not None and in_class(t, b.of):
                    some.append(t)
        out = [have + [one] for have in out for one in some]
    return out


def define(op: Op, table: Table) -> None:
    """Checks the op where it is defined, and makes it known. One that is there may be read again."""
    if op.name in table.defs:
        old = table.defs[op.name].op
        if old is None or old.text != op.text:
            raise MirError(f"'{op.name}' is defined twice")
        return
    found = Effects()
    for generics in choices(op):
        try:
            fn = instance(op, generics, table)
        except MirError as wrong:
            raise MirError(f"in {op.name}: {wrong}") from None
        errors = Verifier(op.scope, table).body(fn)
        if errors:
            raise MirError("\n".join([f"in {op.name}: {e}" for e in errors]))
        for b in fn.blocks:
            for inst in b.insts:
                found.add(effects_of(table, op.scope, inst))
    if op.said and not op.effects.covers(found):
        raise MirError(f"in {op.name}: it says '{op.effects.show()}', and its body may do '{found.show()}'")
    if not op.said:
        op.effects = found
    e = op.effects
    effect = Effect.PURE if e.pure() else Effect.READ if not e.writes and not e.flags else Effect.WRITE
    d = InstDef(op.name, "", [], [], [], None, effect)
    d.op = op
    table.add(d)
