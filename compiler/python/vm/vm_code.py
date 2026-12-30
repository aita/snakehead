# SPDX-License-Identifier: MIT
"""The code of one function while it is generated (vmgen.ml, "the function being compiled"): its words,
registers, jumps, handlers and lines, and its record in the image."""

from __future__ import annotations

from dataclasses import dataclass, field

from hir.hir import (
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    Call,
    CBuiltin,
    Comp,
    Expr,
    ExprStmt,
    FloatLit,
    ForIter,
    ForList,
    ForRange,
    If,
    IntLit,
    Leaf,
    Local,
    Meth,
    Neg,
    Param,
    Raise,
    Return,
    SetField,
    SetIndex,
    Stmt,
    StrLit,
    TAny,
    Test,
    TGen,
    TIter,
    TNone,
    ToFloat,
    Try,
    Ty,
    Unpack,
    Var,
    While,
    With,
    Yield,
    YieldFrom,
    children,
)
from vm.image import Unsupported, float_bits, u8, u16, u32, u64, ztext
from vm.vm_ops import FORGT, JFEQI, MOV
from vm.vm_types import INT_MAX, INT_MIN, Gen, base_ty, global_index, param_word, type_index

TOO_MANY = "a function that needs more than 256 registers"
BIAS = 32768  # an instruction's signed 16-bit field holds its value plus this


@dataclass(eq=False)
class HandlerRange:
    start: int
    end: int
    target: int
    cls: int  # the classref, or -1: any exception
    reg: int


@dataclass(eq=False)
class Loop:
    finally_depth: int  # how many cleanups are open outside it
    breaks: list[int] = field(default_factory=list)  # the jumps to patch to the loop's end
    conts: list[int] = field(default_factory=list)  # the jumps to patch to its continue point


# What a return, break or continue leaving a region runs first


@dataclass(eq=False)
class Final:
    """A finally's body."""

    body: list[Stmt]


@dataclass(eq=False)
class Close:
    """The close() of the generator (in that register) a for loop runs over."""

    reg: int


@dataclass(eq=False)
class Leave:
    """A with's __exit__(None, None, None) on its manager."""

    reg: int
    ty: Ty
    exit: Meth
    line: int


@dataclass(eq=False)
class Handled:
    """An except clause's body: the exception handled before it (in that register) is handled again."""

    reg: int


@dataclass(eq=False)
class Nothing:
    """A try body with except clauses: only left."""


Cleanup = Final | Close | Leave | Handled | Nothing


@dataclass(eq=False)
class Region:
    """A statement around whose code handlers cover: its cleanup, and the ranges of that code which are
    outside it all the same. A jump leaving it copies its cleanup, and those of the statements around
    it, to where the jump is: what they raise is not this statement's to handle."""

    cleanup: Cleanup
    holes: list[tuple[int, int]] = field(default_factory=list)


class Code:
    def __init__(self) -> None:
        self.words: list[int] = []
        self.vars: dict[int, int] = {}  # each variable's register, by its id (below 0: the compiler's own)
        self.var_regs: dict[int, bool] = {}  # the registers that are a variable's
        self.top = 0
        self.maxreg = 0
        self.fresh = -1  # a register that holds nothing yet: the next into() may use it
        self.lines: list[tuple[int, int]] = []
        self.line = 0
        self.handlers: list[HandlerRange] = []
        self.loops: list[Loop] = []  # the innermost last
        self.regions: list[Region] = []  # those of the statements around, the innermost last
        self.self_reg = 0
        self.yields: Ty = TNone()
        self.rtypes: list[tuple[int, Ty]] = []  # the registers that only ever hold one variable's values

    # -- words --

    def here(self) -> int:
        return len(self.words)

    def word(self, w: int) -> None:
        self.words.append(w & 0xFFFFFFFF)

    # (a call without arguments at the top of the registers gives its result there: a register of the function's too)
    def abc(self, op: int, a: int, b: int, c: int) -> None:
        if a >= self.maxreg:
            self.maxreg = a + 1
        self.words.append((op | a << 8 | b << 16 | c << 24) & 0xFFFFFFFF)

    def abx(self, op: int, a: int, bx: int) -> None:
        if a >= self.maxreg:
            self.maxreg = a + 1
        self.words.append(op | a << 8 | (bx & 0xFFFF) << 16)

    def move(self, d: int, r: int) -> None:
        if d != r:
            self.words.append(MOV | d << 8 | r << 16)

    # -- jumps --

    def jump(self, op: int, a: int) -> int:
        """A jump to patch: its position."""
        self.abx(op, a, 0)
        return len(self.words) - 1

    def jump_words(self, op: int, a: int, b: int, c: int) -> int:
        """One whose offset is the word after it (32 bits, from the instruction after that)."""
        self.abc(op, a, b, c)
        self.words.append(0)
        return len(self.words) - 2

    def patch(self, at: int, target: int) -> None:
        w = self.words[at]
        if JFEQI <= w & 255 <= FORGT:
            self.words[at + 1] = target - (at + 2) & 0xFFFFFFFF
            return
        off = target - (at + 1)
        if off < -BIAS or off >= BIAS:
            raise ValueError("vmgen: a jump too long")
        self.words[at] = w & 0xFFFF | (off + BIAS & 0xFFFF) << 16

    def patch_here(self, ats: list[int]) -> None:
        for at in ats:
            self.patch(at, len(self.words))

    def jump_to(self, op: int, a: int, target: int) -> None:
        self.patch(self.jump(op, a), target)

    # -- regions --

    def enter_region(self, cleanup: Cleanup) -> Region:
        region = Region(cleanup)
        self.regions.append(region)
        return region

    def add_handler(self, start: int, stop: int, holes: list[tuple[int, int]], cls: int, target: int, reg: int) -> None:
        """The handler of a region's code from start to stop, its holes left out."""
        begin = start
        for a, b in sorted(holes):
            if a >= start and b <= stop:
                if a > begin:
                    self.handlers.append(HandlerRange(begin, a, target, cls, reg))
                begin = b
        if stop > begin:
            self.handlers.append(HandlerRange(begin, stop, target, cls, reg))

    # -- registers --

    def temp(self, line: int) -> int:
        r = self.top
        if r > 255:
            raise Unsupported(TOO_MANY, line)
        self.top = r + 1
        if self.top > self.maxreg:
            self.maxreg = self.top
        return r

    def temps(self, n: int, line: int) -> int:
        r = self.top
        if r + n > 255:
            raise Unsupported(TOO_MANY, line)
        self.top = r + n
        if self.top > self.maxreg:
            self.maxreg = self.top
        return r

    def reg_of(self, v: Var, line: int) -> int:
        known = self.vars.get(v.id)
        if known is not None:
            return known
        r = self.temp(line)
        self.vars[v.id] = r
        self.var_regs[r] = True
        return r

    def at_line(self, line: int) -> None:
        if line > 0 and line != self.line:
            self.line = line
            self.lines.append((len(self.words), line))

    def reg_local(self, r: int, ty: Ty, line: int) -> Expr:
        """A register read as a local of type ty (in an expression the compiler builds)."""
        return self.named_reg(-1 - r, r, ty, line)

    def named_reg(self, vid: int, r: int, ty: Ty, line: int) -> Expr:
        self.vars[vid] = r
        return Expr(Local(Var(vid, ty, False, False, False)), ty, line)


# -- the locals: given registers before the code -------------------------------------------------------


SENT: dict[int, Var] = {}  # sent_var()'s, by the statement


def sent_var(s: Stmt) -> Var | None:
    """What a `yield from` takes the values sent into, for its generator: a variable of the send type, not a temporary,
    so that a value that dynamic code sends is read as that type (sent_as in the VM)."""
    match s.s:
        case YieldFrom(e, _):
            match base_ty(e.ty):
                case TGen(_, sent, _) if not isinstance(sent, (TAny, TNone)):
                    v = SENT.get(s.id)
                    if v is None:
                        v = Var(0x30000000 + len(SENT), sent, False, False, False, "$sent")
                        SENT[s.id] = v
                    return v
                case _:
                    return None
        case _:
            return None


class Locals:
    """The locals of a body in the order it names them."""

    def __init__(self) -> None:
        self.seen: dict[int, bool] = {}
        self.vars: list[Var] = []

    def add(self, v: Var) -> None:
        if not v.is_global:
            self.add_result(v)

    def add_result(self, v: Var) -> None:
        if v.id not in self.seen:
            self.seen[v.id] = True
            self.vars.append(v)

    def block(self, ss: list[Stmt]) -> None:
        for s in ss:
            self.stmt(s)

    def optional(self, v: Var | None) -> None:
        if v is not None:
            self.add(v)

    def stmt(self, s: Stmt) -> None:
        match s.s:
            case Assign(x, e) | AugLocal(x, _, e):
                self.add(x)
                self.expr(e)
            case Unpack(xs, e):
                for x in xs:
                    self.add(x)
                self.expr(e)
            case ForRange(x, a, b, _, body):
                self.add(x)
                self.expr(a)
                self.expr(b)
                self.block(body)
            case ForList(x, e, body) | ForIter(x, e, body):
                self.add(x)
                self.expr(e)
                self.block(body)
            case Yield(e, t) | YieldFrom(e, t) | Await(e, t):
                self.optional(sent_var(s))
                self.optional(t)
                self.expr(e)
            case If(c, then, orelse):
                self.expr(c)
                self.block(then)
                self.block(orelse)
            case While(c, body):
                self.expr(c)
                self.block(body)
            case Try(body, hs, orelse, final):
                self.block(body)
                for h in hs:
                    self.optional(h.var)
                    self.block(h.body)
                self.block(orelse)
                self.block(final)
            case With(m, t, _, _, body):
                self.optional(t)
                self.expr(m)
                self.block(body)
            case ExprStmt(e):
                self.expr(e)
            case Return(v) | Raise(v, _):
                if v is not None:
                    self.expr(v)
            case SetField(a, b):
                self.expr(a)
                self.expr(b)
            case SetIndex(a, b, c) | AugIndex(a, b, _, c):
                self.expr(a)
                self.expr(b)
                self.expr(c)
            case AugField(a, _, _, b):
                self.expr(a)
                self.expr(b)
            case BaseInit(_, args):
                for y in args:
                    self.expr(y)
            case _:
                pass

    def expr(self, x: Expr) -> None:
        match x.e:
            case Local() | IntLit() | StrLit() | Leaf():
                pass
            case Comp(body, result):
                self.add_result(result)
                self.block(body)
            case _:
                for y in children(x):
                    self.expr(y)


# -- a function's record ------------------------------------------------------------------------------


def default_word(g: Gen, b: bytearray, d: Expr | None) -> None:
    """A parameter's default, for a call of a function value from dynamic code: 0 none (required), 1 None,
    2 False, 3 True, 4 an int, 5 a float, 6 a str, 8 omitted (dynamic code's of a default made when the
    def ran), 9 a global that holds it and its type, 7 another expression."""
    if d is None:
        u8(b, 0)
        return
    match d.e:
        case Call(CBuiltin(built), [x]) if built.op == "any_box":
            default_word(g, b, x)
        case Call(CBuiltin(built), []) if built.op == "dynamic" and built.name == "builtin:omitted":
            u8(b, 8)
        case Test("to_union" | "widen_union", x):
            default_word(g, b, x)
        case Leaf("none"):
            u8(b, 1)
        case Leaf("bool", v):
            u8(b, 2 + v)
        case IntLit(n) if INT_MIN <= n <= INT_MAX:
            u8(b, 4)
            u64(b, n)
        case Neg(Expr(e=IntLit(n))) if INT_MIN <= n <= INT_MAX:
            u8(b, 4)
            u64(b, -n)
        case FloatLit(_, bits):
            u8(b, 5)
            u64(b, bits)
        case ToFloat(Expr(e=IntLit(n))) if INT_MIN <= n <= INT_MAX:
            u8(b, 5)
            u64(b, float_bits(n))
        case Neg(Expr(e=FloatLit(_, bits))):
            u8(b, 5)
            u64(b, bits ^ 1 << 63)
        case StrLit(_, data, False):
            u8(b, 6)
            u32(b, len(data))
            b.extend(data)
        case Local(made) if made.is_global:  # computed where the def ran
            u8(b, 9)
            u32(b, global_index(g, made, d.line))
            u32(b, type_index(g, made.ty, d.line))
        case _:
            u8(b, 7)


# DYNTO's C, and a parameter's: what becomes of the list a typed one is made of
LENT = ["keep", "read", "hold", "back", "refuse", "bytes"]


def param_kind(kind: str) -> int:
    match kind:
        case "positional":
            return 0
        case "positional_only":
            return 1
        case "keyword_only":
            return 2
        case "var_args":
            return 3
        case _:
            return 4


@dataclass(eq=False)
class Frame:
    """What a function's record says beside its code."""

    link: str
    shown: str
    qual: str
    file: str
    line: int
    nparams: int
    params: list[Param]
    ret: Ty | None
    types: list[Ty] = field(default_factory=list)  # the parameters', where they have no records


def type_word(g: Gen, t: Ty | None, line: int) -> int:
    """1 + a type's index; 0: none, or one dynamic code cannot pass."""
    if t is None:
        return 0
    try:
        return 1 + type_index(g, t, line)
    except Unsupported:
        return 0


def source_line(g: Gen, file: str, line: int) -> str:
    lines = g.lines.get(file)
    if lines is None or line < 1 or line > len(lines):
        return ""
    return lines[line - 1].strip(" \t\n\r\f")


def emit_func(g: Gen, f: Frame, code: Code) -> None:
    b = bytearray()
    ztext(b, f.link.encode("utf-8"))
    ztext(b, f.shown.encode("utf-8"))
    ztext(b, f.qual.encode("utf-8"))
    ztext(b, b"" if f.shown.startswith("$") else f.file.encode("utf-8"))  # (without one: in no traceback)
    u32(b, max(0, f.line))
    u16(b, f.nparams)
    u16(b, max(code.maxreg, f.nparams, 1))
    # the parameters' and the result's types, then what a generator yields and returns, for dynamic code
    types = f.types if len(f.params) == 0 else [p.var.ty for p in f.params]
    for _ in range(f.nparams - len(types)):
        u32(b, 0)
    for t in types:
        u32(b, param_word(g, t, f.line))
    u32(b, type_word(g, f.ret, f.line))
    yields: Ty | None = None
    returns: Ty | None = None
    match f.ret:
        case TIter(t):
            yields = t
        case TGen(t, _, last):
            yields = t
            returns = last
        case _:
            pass
    u32(b, type_word(g, yields, f.line))
    u32(b, type_word(g, returns, f.line))
    # the parameters' names, kinds and defaults; a method's self first
    for _ in range(f.nparams - len(f.params)):
        u32(b, 0)
        u8(b, 1)
        u8(b, 0)
    for p in f.params:
        name = p.name.encode("utf-8")
        u32(b, len(name))
        b.extend(name)
        u8(b, param_kind(p.kind) | LENT.index(p.lent) << 4)
        default_word(g, b, p.default)
    u32(b, len(code.words))
    rest = bytearray()
    for w in code.words:
        u32(rest, w)
    im = g.image
    for _, line in code.lines:
        if f.file != "" and (f.file, line) not in im.src_lines:
            shown = source_line(g, f.file, line)
            if shown != "":
                im.src_lines[(f.file, line)] = shown
    u32(rest, len(code.lines))
    for pc, line in code.lines:
        u32(rest, pc)
        u32(rest, line)
    u32(rest, len(code.handlers))
    for h in code.handlers:
        u32(rest, h.start)
        u32(rest, h.end)
        u32(rest, h.target)
        u32(rest, h.cls)
        u16(rest, h.reg)
        u16(rest, 0)
    typed: list[tuple[int, int]] = []
    for reg, held in sorted(code.rtypes, key=lambda x: x[0]):
        k = type_word(g, held, f.line)
        if k != 0:
            typed.append((reg, k))
    u32(rest, len(typed))
    for reg, k in typed:
        u16(rest, reg)
        u16(rest, 0)
        u32(rest, k)
    im.add_func(b, rest)
