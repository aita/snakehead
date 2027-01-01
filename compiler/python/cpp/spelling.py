# SPDX-License-Identifier: MIT
"""How generated C++ writes names (compiler/ocaml/src/cpp/spelling.ml; docs/design/readable-cpp.md, "Names"). The
passes and the lowering write each in full; the printer (emit.py) gives every line of a module's namespace its short
names, by what is computed here:

- snakehead:: is py:: (namespace py = snakehead;);
- a type of the runtime's (SHORT_TYPES) stands alone, by a using-declaration, unless the module has something else of
  that name: any name of its own that code could take for it, a local too, or one of a class it derives from;
- ::snk::shop::total, of the module shop itself, is shop::total;
- a local that the compiler named after its place (snk_h_v_i_26_15) has the program's name again."""

from __future__ import annotations

from dataclasses import dataclass, field, replace
from typing import Final

from cpp.cpp import (
    MARK_NONE,
    MARK_OPTIONAL,
    Arrow,
    Bin,
    Block,
    Brace,
    Braced,
    Call,
    Check,
    Cond,
    DBlank,
    Decl,
    DeclS,
    DFunc,
    DNamespace,
    Dot,
    DStruct,
    DText,
    Eq,
    Expr,
    ExprS,
    File,
    For,
    ForEach,
    Func,
    Id,
    If,
    Index,
    Init,
    Line,
    Lined,
    MField,
    MFunc,
    Member,
    MText,
    Names,
    NoInit,
    Post,
    Return,
    Rows,
    Stmt,
    Switch,
    TestS,
    TRaise,
    TMissed,
    TRequire,
    TryGuard,
    Un,
    While,
    WithGuard,
)
from semantic.names import is_cpp_keyword

SHORT_TYPES: Final[set[str]] = set(
    (
        "Any Int Iterator Generator Object Optional bytearray bytes dict fn frozenset list none set str tuple_of "
        "ArithmeticError AssertionError AttributeError BaseException BlockingIOError BrokenPipeError BufferError "
        "ChildProcessError ConnectionAbortedError ConnectionError ConnectionRefusedError ConnectionResetError EOFError "
        "Exception FileExistsError FileNotFoundError FloatingPointError GeneratorExit ImportError IndexError "
        "InterruptedError IsADirectoryError KeyError KeyboardInterrupt LookupError MemoryError ModuleNotFoundError "
        "NameError NotADirectoryError NotImplementedError OSError OverflowError PermissionError ProcessLookupError "
        "RecursionError ReferenceError RuntimeError StopIteration SystemExit TimeoutError TypeError UnboundLocalError "
        "UnicodeDecodeError UnicodeEncodeError UnicodeError ValueError ZeroDivisionError"
    ).split(" ")
)


# -- a line of C++ by its words ---------------------------------------------------------------

FREE: Final = 0  # a name looked up where it stands
RUNTIME: Final = 1  # X of snakehead::X; the word starts at snakehead
OTHER: Final = 2  # a member, or a name of another namespace


@dataclass
class Word:
    """A word of a text: where it starts and ends, its kind."""

    start: int
    end: int
    kind: int


def ident_char(c: str) -> bool:
    return "a" <= c <= "z" or "A" <= c <= "Z" or "0" <= c <= "9" or c == "_"


def word_end(text: str, i: int) -> int:
    n = len(text)
    while i < n and ident_char(text[i]):
        i += 1
    return i


def words_of(text: str) -> list[Word]:
    """The words of a text outside its literals and its comment."""
    out: list[Word] = []
    n = len(text)
    i = 0
    quote = False
    while i < n:
        c = text[i]
        if quote:
            if c == "\\":
                i += 1
            elif c == '"':
                quote = False
            i += 1
        elif c == '"':
            quote = True
            i += 1
        elif c == "'" and i + 2 < n and text[i + 1] != "\\" and text[i + 2] == "'":
            i += 3
        elif c == "'" and i + 3 < n and text[i + 1] == "\\" and text[i + 3] == "'":
            i += 4
        elif c == "/" and text.startswith("// ", i) and (i == 0 or text[i - 1] == " " or text[i - 1] == "\n"):
            i = text.find("\n", i)
            if i < 0:
                break
        elif ident_char(c):
            e = word_end(text, i)
            before = text[max(0, i - 3) : i]
            if "0" <= c <= "9":
                pass
            elif before.endswith("::") or before.endswith("->") or (before.endswith(".") and before != "..."):
                out.append(Word(i, e, OTHER))
            elif text[i:e] == "snakehead" and text.startswith("::", e) and word_end(text, e + 2) > e + 2:
                e = word_end(text, e + 2)
                out.append(Word(i, e, RUNTIME))
            else:
                out.append(Word(i, e, FREE))
            i = e
        else:
            i += 1
    return out


# -- T | None ----------------------------------------------------------------------------------

OPTIONAL_OPEN: Final = "std::variant<"


@dataclass
class TypeArgs:
    """The end of a type's argument list, and its commas."""

    close: int
    commas: list[int]


def type_args(text: str, start: int) -> TypeArgs | None:
    depth = 0
    commas: list[int] = []
    before = ""
    for i in range(start, len(text)):
        c = text[i]
        if c == "<" or c == "(" or c == "[" or c == "{":
            depth += 1
        elif c == ">" and before == "-":
            pass
        elif c == ">" and depth == 0:
            return TypeArgs(i, commas)
        elif c == ">" or c == ")" or c == "]" or c == "}":
            depth -= 1
        elif c == "," and depth == 0:
            commas.append(i)
        before = c
    return None


def optionals(text: str) -> str:
    """A type T | None as snakehead::Optional<T>, and how one is made, in a line of C++ or a part of one; what
    stands in a string literal or behind // is left."""
    if OPTIONAL_OPEN not in text:
        return text
    out: list[str] = []
    optionals_part(text, 0, len(text), out)
    return "".join(out)


def optionals_part(text: str, i: int, stop: int, out: list[str]) -> None:
    quote = False
    start = i  # what is not yet in out
    while i < stop:
        c = text[i]
        if quote:
            if c == "\\":
                i += 1
            elif c == '"':
                quote = False
        elif c == '"':
            quote = True
        elif c == " " and text.startswith(" // ", i):
            break
        elif c == "s" and text.startswith(OPTIONAL_OPEN, i):
            args = type_args(text, i + len(OPTIONAL_OPEN))
            if args is not None and len(args.commas) == 1 and args.close < stop:
                comma = args.commas[0]
                if text[comma : args.close] == ", std::monostate":
                    out.append(text[start:i] + "snakehead::Optional<")
                    optionals_part(text, i + len(OPTIONAL_OPEN), comma, out)
                    i = args.close + 1
                    if text.startswith("{std::in_place_index<0>", i):
                        out.append(">{snakehead::some")
                        i += len("{std::in_place_index<0>")
                    elif text.startswith("{std::in_place_index<1>", i):
                        out.append(">{snakehead::nothing")
                        i += len("{std::in_place_index<1>")
                    else:
                        out.append(">")
                    start = i
                    continue
            i += len(OPTIONAL_OPEN) - 1
        i += 1
    out.append(text[start:stop])


# -- the short names ---------------------------------------------------------------------------


class InForce:
    """The names of the namespace being printed, and the new names of the locals of the function."""

    def __init__(self) -> None:
        self.names: Names | None = None
        self.locals: dict[str, str] = {}
        self.unions: dict[str, str] = {}  # the long unions of the module that have names (name_unions), by their text in full


in_force = InForce()

NO_NAMES: Final[set[str]] = set()


def local(name: str) -> str:
    return in_force.locals.get(name, name)


# What stands between these two in a text (or after the first) keeps its full names: in_full.
FULL_FROM: Final = "\x06"  # (not those of the printer's own marks: emit)
FULL_TO: Final = "\x07"


def respell(text: str) -> str:
    i = text.find(FULL_FROM)
    if i < 0:
        return respell_part(text)
    j = text.find(FULL_TO, i)
    if j < 0:
        j = len(text)
    rest = respell(text[j + 1 :]) if j + 1 < len(text) else ""
    return respell_part(text[:i]) + optionals(text[i + 1 : j]) + rest


# -- names for long unions ---------------------------------------------------------------------

MANY: Final = 8


def long_union(text: str, i: int) -> int:
    """The end of the union of many members that starts at i, or 0."""
    args = type_args(text, i + len(OPTIONAL_OPEN))
    return args.close + 1 if args is not None and len(args.commas) >= MANY else 0


def with_unions(text: str) -> str:
    unions = in_force.unions
    if not unions:
        return text
    out: list[str] = []
    last = 0
    i = text.find(OPTIONAL_OPEN)
    while i >= 0:
        stop = long_union(text, i)
        name = unions.get(text[i:stop]) if stop > 0 else None
        if name is not None:
            out.append(text[last:i] + name)
            last = stop
            i = text.find(OPTIONAL_OPEN, stop)
        else:
            i = text.find(OPTIONAL_OPEN, i + len(OPTIONAL_OPEN))
    return "".join(out) + text[last:] if last > 0 else text


def respell_part(text: str) -> str:
    s = in_force.names
    text = optionals(text if s is None else with_unions(text))
    renamed = in_force.locals
    if s is None and not renamed:
        return text
    if "snakehead::" not in text and "snk" not in text:
        return text
    bare = s.bare if s is not None and not text.startswith("using snakehead::") else NO_NAMES
    alias = s is not None and s.alias
    own = s.ns if s is not None and s.own else ""
    out: list[str] = []
    last = 0
    for w in words_of(text):
        i = w.start
        if w.kind == RUNTIME:
            x = text[i + 11 : w.end]
            if x in bare:
                out.append(text[last:i] + x)
                last = w.end
            elif alias:
                out.append(text[last:i] + "py::" + x)
                last = w.end
        elif w.kind == FREE:
            name = renamed.get(text[i : w.end])
            if name is not None:
                out.append(text[last:i] + name)
                last = w.end
        elif own != "" and w.end - i == 3 and text.startswith(own + "::", i):
            # ::snk::shop::total: the word is snk
            if i < 3 or not (ident_char(text[i - 3]) or text[i - 3] == ">"):
                out.append(text[last : i - 2] + own[own.rindex(":") + 1 :])
                last = i + len(own)
    if not out:
        return text
    out.append(text[last:])
    return "".join(out)


# -- what a file has ---------------------------------------------------------------------------


@dataclass
class Found:
    free: set[str] = field(default_factory=set)  # the names it looks up where they stand, those it declares among them
    runtime: set[str] = field(default_factory=set)  # X of each snakehead::X
    types: set[str] = field(default_factory=set)  # the types it declares
    reads_optional: bool = False

    def text(self, text: str) -> None:
        text = optionals(text)
        before = ""
        for w in words_of(text):
            if w.kind == RUNTIME:
                self.runtime.add(text[w.start + 11 : w.end])
            elif w.kind == FREE:
                x = text[w.start : w.end]
                self.free.add(x)
                if before in ("struct", "class", "enum", "using", "typename", "concept"):
                    self.types.add(x)
            before = text[w.start : w.end]

    def exprs(self, es: list[Expr]) -> None:
        for e in es:
            self.expr(e)

    def expr(self, e: Expr) -> None:
        match e:
            case Id(s):
                self.text(s)
            case Line():
                pass
            case Call(f, args):
                self.expr(f)
                self.exprs(args)
            case Bin(_, a, b) | Index(a, b):
                self.expr(a)
                self.expr(b)
            case Un(_, a) | Dot(a, _) | Arrow(a, _) | Post(_, a):
                self.expr(a)
            case Lined(id, a):
                if id == MARK_OPTIONAL:
                    self.reads_optional = True
                elif id == MARK_NONE:
                    self.runtime.add("none")
                self.expr(a)
            case Cond(c, a, b):
                self.expr(c)
                self.expr(a)
                self.expr(b)
            case Braced(t, items):
                if t is not None:
                    self.text(t)
                self.exprs(items)
            case Rows(make, row, rows):
                self.text(make)
                self.text(row)
                self.exprs(rows)

    def init(self, i: Init) -> None:
        match i:
            case Eq(e):
                self.expr(e)
            case Brace(es):
                self.exprs(es)
            case _:
                pass

    def block(self, body: list[Stmt]) -> None:
        for x in body:
            self.stmt(x)

    def stmt(self, x: Stmt) -> None:
        match x.st:
            case DeclS(t, n, i):
                self.text(t)
                self.text(n)
                self.init(i)
            case ExprS(e) | TestS(TRequire(e, _)) | TestS(TMissed(e, _)) | TestS(TRaise(e, _)):
                self.expr(e)
            case Return(result):
                if result is not None:
                    self.expr(result)
            case If(c, a, b):
                self.expr(c)
                self.block(a)
                self.block(b)
            case Check(c, s):
                self.expr(c)
                self.stmt(s)
            case While(c, a) | Switch(c, a):
                self.expr(c)
                self.block(a)
            case For(var_type, var, start, c, step, a):
                if var_type is not None:
                    self.text(var_type)
                self.text(var)
                self.exprs([start, c, step])
                self.block(a)
            case ForEach(t, n, c, a):
                self.text(t)
                self.text(n)
                self.expr(c)
                self.block(a)
            case Block(a):
                self.block(a)
            case TryGuard(a, clauses, otherwise, finally_):
                self.block(a)
                for h in clauses:
                    for t in h.classes:
                        self.text(t)
                    if h.name is not None:
                        self.text(h.name)
                    self.block(h.body)
                self.block(otherwise if otherwise is not None else [])
                self.block(finally_ if finally_ is not None else [])
            case WithGuard(m, t, name, a, b, _):
                self.expr(m)
                self.text(t)
                if name is not None:
                    self.text(name)
                self.block(a)
                self.block(b)
            case _:
                pass

    def func(self, f: Func, bodies: bool) -> None:
        if bodies:
            self.text(f.prefix)
        self.text(f.ret)
        self.text(f.name)
        for p in f.params:
            self.text(p)
        if bodies:
            for m in f.inits:
                self.text(m.name)
                self.expr(m.value)
            self.block(f.body)

    def decl(self, d: Decl, bodies: bool) -> None:
        """bodies: the functions' too."""
        match d:
            case DText(t):
                if not t.startswith("#"):
                    self.text(t)
            case DStruct(_, name, base, members, _):
                self.text(name)
                k = name.rfind(">") if name.startswith("template") else -1
                self.text("struct " + (name[k + 1 :] if 0 <= k < len(name) - 1 else name).strip())
                if base is not None:
                    self.text(base)
                for m in members:
                    match m:
                        case MField(t, n, i):
                            self.text(t)
                            self.text(n)
                            self.init(i)
                        case MText(t):
                            self.text(t)
                        case MFunc(f):
                            self.func(f, bodies)
                        case _:
                            pass
            case DFunc(f):
                self.func(f, bodies)
            case DNamespace(_, _, ds):
                for x in ds:
                    self.decl(x, bodies)
            case _:
                pass


def of_decls(ds: list[Decl], bodies: bool) -> Found:
    found = Found()
    for d in ds:
        found.decl(d, bodies)
    return found


class UnionUses(Found):
    """The unions of many members that a file writes, the outer ones first, and how often."""

    def __init__(self) -> None:
        super().__init__()
        self.uses: dict[str, int] = {}

    def text(self, text: str) -> None:
        i = text.find(OPTIONAL_OPEN)
        while i >= 0:
            stop = long_union(text, i)
            if stop > 0:
                u = text[i:stop]
                if u in self.uses:
                    self.uses[u] += 1
                elif u not in in_force.unions:
                    self.uses[u] = 1
                self.text(u[1:])
                i = text.find(OPTIONAL_OPEN, stop)
            else:
                i = text.find(OPTIONAL_OPEN, i + len(OPTIONAL_OPEN))


SOURCE_UNION: Final = "snk_union_s"
LEAST: Final = 8
KNOWN: Final[set[str]] = {"std", "const", "void", "bool", "double"}


def own_structs(ds: list[Decl], out: set[str]) -> None:
    for d in ds:
        match d:
            case DStruct(_, name) if name != "" and all(ident_char(c) for c in name):
                out.add(name)
            case DNamespace(_, _, inner):
                own_structs(inner, out)
            case _:
                pass


def union_names(prefix: str, f: File, structs: set[str]) -> list[Decl]:
    found = UnionUses()
    for d in f.decls:
        found.decl(d, True)
    out: list[Decl] = []
    declared: set[str] = set()
    n = 0
    for u, uses in found.uses.items():
        if uses < LEAST:
            continue
        # the module's own classes it has; one with another name of the module's own is written out
        names = [u[w.start : w.end] for w in words_of(u) if w.kind == FREE]
        mine = [x for x in names if not ("0" <= x[0] <= "9" or x in KNOWN)]
        if not all(x in structs for x in mine):
            continue
        n += 1
        in_force.unions[u] = f"{prefix}{n}"
        for x in mine:
            if x not in declared:
                declared.add(x)
                out.append(DText(f"struct {x};"))
        out.append(DText(f"using {prefix}{n} = {FULL_FROM}{u}{FULL_TO};"))
    return out


@dataclass
class UnionNames:
    header: list[Decl]
    source: list[Decl]


def name_unions(two: "TwoFiles") -> UnionNames:
    """The unions of many members that a module's header writes often, and those its source does: their definitions, for each."""
    in_force.unions.clear()
    structs: set[str] = set()
    own_structs(two.header.decls, structs)
    header = union_names("snk_union_", two.header, structs)
    return UnionNames(header, union_names(SOURCE_UNION, two.source, structs))


def forget_source_unions() -> None:
    """Once the source is printed, for the header, which has none of its."""
    for u, name in list(in_force.unions.items()):
        if name.startswith(SOURCE_UNION):
            del in_force.unions[u]


def class_bases(ds: list[Decl], out: list[str]) -> None:
    for d in ds:
        match d:
            case DStruct(_, _, base, _, _):
                if base is not None:
                    out.append(base)
            case DNamespace(_, _, inner):
                class_bases(inner, out)
            case _:
                pass


@dataclass
class ModuleNames:
    """A module for the names of others: its namespace, what its declarations have (no function's body), and what the classes
    of its own derive from."""

    ns: str
    declared: Found
    bases: list[str]


def names_of(ns: str, f: File) -> ModuleNames:
    bases: list[str] = []
    class_bases(f.decls, bases)
    return ModuleNames(ns, of_decls(f.decls, False), bases)


def with_bases(all_: list[ModuleNames], m: ModuleNames, seen: list[ModuleNames]) -> None:
    """m and the modules whose classes its own derive from."""
    if any(m.ns == s.ns for s in seen):
        return
    seen.append(m)
    for o in all_:
        if any("::" + o.ns + "::" in b for b in m.bases):
            with_bases(all_, o, seen)


def mentions(within: list[str], text: str, ns: str) -> bool:
    """Does the text of a unit whose modules' namespaces are `within` name something of the namespace ns: in full, or
    by the short name of a package's own (::snk::re::_engine:: is re::_engine:: in snk::re; respell)?"""
    if "::" + ns + "::" in text:
        return True
    return any(ns.startswith(own + "::") and ns[own.rfind(":") + 1 :] + "::" in text for own in within)


def hiding(all_: list[ModuleNames], m: ModuleNames) -> set[str]:
    """The names that hide a type of the runtime's in module m: its own, those of the modules whose classes it
    derives from, and those of the modules inside its namespace."""
    seen: list[ModuleNames] = []
    with_bases(all_, m, seen)
    out: set[str] = set()
    for s in seen:
        out |= s.declared.free
    for o in all_:
        if o.ns.startswith(m.ns + "::"):
            out.add(o.ns[len(m.ns) + 2 :].split(":")[0])
    return out


def joined(ds: list[Decl]) -> list[Decl]:
    """Neighbouring blocks of one namespace as one (neither exported, or both)."""
    out: list[Decl] = []
    for d in ds:
        last = out[-1] if out else None
        if isinstance(d, DNamespace) and isinstance(last, DNamespace) and last.name == d.name and last.exported == d.exported:
            out[-1] = DNamespace(d.name, d.exported, last.decls + [DBlank()] + d.decls)
        else:
            out.append(d)
    return out


@dataclass
class TwoFiles:
    """A header and its source, or an interface unit and its implementation unit."""

    header: File
    source: File


@dataclass
class Short:
    """What a file writes short, and the lines that declare it."""

    lines: list[str]
    names: Names


def short_names(f: File, m: ModuleNames, given: set[str], hidden: set[str], alias: bool, own: bool) -> Short:
    has = of_decls(f.decls, True)
    bare = (SHORT_TYPES & has.runtime) - (hidden | has.free)
    q = "py::" if alias else "snakehead::"
    lines: list[str] = []
    using = sorted(bare - given)
    if using:
        lines.append("using " + ", ".join([q + x for x in using]) + ";")
    if has.reads_optional:
        lines.append("using " + q + "operator*;")
    return Short(lines, Names(m.ns, alias, bare, own))


FILE_CONSTANT: Final = "inline constexpr const char* snk_file_ ="


def is_file_constant(d: Decl) -> bool:
    return isinstance(d, DText) and d.text.startswith(FILE_CONSTANT)


@dataclass
class WithoutFile:
    """A header without the name of the module's file, and that constant."""

    header: File
    constant: str


def split_file_constant(header: File) -> WithoutFile:
    """The name of the module's file, which the functions' heads take, out of the header where nothing in it uses it: a
    module that is only moved changes no header."""
    decls: list[Decl] = []
    constant = ""
    for d in header.decls:
        if isinstance(d, DNamespace) and constant == "":
            for x in d.decls:
                if isinstance(x, DText) and is_file_constant(x):
                    constant = x.text.removeprefix("inline ")
            if constant != "":
                ds = [x for x in d.decls if not is_file_constant(x)]
                if ds and isinstance(ds[0], DBlank):
                    ds = ds[1:]
                if ds:
                    decls.append(DNamespace(d.name, d.exported, ds))
                continue
        decls.append(d)
    if constant == "" or "snk_file_" in of_decls(decls, True).free:
        return WithoutFile(header, "")
    return WithoutFile(replace(header, decls=decls), constant)


def full_defaults(t: str) -> str:
    """A declaration's text (or a parameter's) with what stands after each " = " marked to keep its full names: up to
    the ", ", the bracket or the semicolon that ends it."""
    if " = " not in t:
        return t
    out: list[str] = []
    depth = -1  # of the brackets open in the value under way, or -1 outside one
    quoted = False
    i = 0
    while i < len(t):
        c = t[i]
        if quoted:
            if c == "\\" and i + 1 < len(t):
                out.append(c)
                i += 1
                c = t[i]
            elif c == '"':
                quoted = False
        elif c == '"':
            quoted = True
        elif depth < 0:
            if t.startswith(" = ", i):
                out.append(" = " + FULL_FROM)
                depth = 0
                i += 3
                continue
        elif c in "([{<":
            depth += 1
        elif depth == 0 and c in "),;":
            out.append(FULL_TO)
            depth = -1
        elif depth > 0 and c in ")]}>":
            depth -= 1
        out.append(c)
        i += 1
    if depth >= 0:
        out.append(FULL_TO)
    return "".join(out)


def full_func(f: Func) -> Func:
    return replace(f, params=[full_defaults(p) for p in f.params])


def full_member(m: Member, template: bool) -> Member:
    match m:
        case MFunc(f) if template or f.prefix.startswith("template"):
            return MFunc(full_func(f))
        case MText(t) if (template or t.startswith("template")) and not t.startswith("//"):
            return MText(full_defaults(t))
        case MField(t, n, init) if template and not isinstance(init, NoInit):
            return MField(t, n + FULL_FROM, init)
        case _:
            return m


def in_full(ds: list[Decl]) -> list[Decl]:
    """The default arguments of an interface's templates, and what the fields of its class templates start with, in
    full names: MSVC (19.44) reads them anew in the unit that instantiates the template, and does not find the
    interface's alias and using-declarations from there."""
    out: list[Decl] = []
    for d in ds:
        match d:
            case DNamespace(name, exported, decls):
                out.append(DNamespace(name, exported, in_full(decls)))
            case DFunc(f) if f.prefix.startswith("template"):
                out.append(DFunc(full_func(f)))
            case DText(t) if t.startswith("template"):
                out.append(DText(full_defaults(t)))
            case DStruct(comment, name, base, members, src):
                template = name.startswith("template")
                out.append(DStruct(comment, name, base, [full_member(m, template) for m in members], src))
            case _:
                out.append(d)
    return out


def give(all_: list[ModuleNames], m: ModuleNames, two: TwoFiles) -> TwoFiles:
    """A module's header and source with their short names, and the declarations of those at the top of their namespace."""
    without = split_file_constant(two.header)
    two = TwoFiles(without.header, two.source)
    hidden = hiding(all_, m)
    types = set(m.declared.types)
    for o in all_:
        if o.ns.startswith(m.ns + "::"):
            types.add(o.ns[len(m.ns) + 2 :].split(":")[0])
    last = m.ns[m.ns.rfind(":") + 1 :]
    alias = "py" not in types
    own = last != "" and last != m.ns and last not in types
    h = short_names(two.header, m, NO_NAMES, hidden, alias, own)
    lines = (["namespace py = snakehead;"] if alias else []) + h.lines
    header = replace(two.header, names=[h.names])
    if lines:
        top: list[Decl] = [DNamespace(m.ns, False, [DText(t) for t in lines])]
        header.decls = joined(top + header.decls)
    # an implementation unit has them all itself: MSVC (19.44) does not find there what the interface declares without
    # exporting it, if it is an alias of a namespace or a using-declaration
    unit = two.source.module_name is not None
    s = short_names(two.source, m, NO_NAMES if unit else h.names.bare, hidden, alias, own)
    source = replace(two.source, names=[s.names])
    alias_line = ["namespace py = snakehead;"] if unit and alias else []
    top_lines: list[Decl] = [DText(t) for t in alias_line + s.lines]
    if without.constant != "":
        if top_lines:
            top_lines.append(DBlank())
        top_lines.append(DText(without.constant))
    if top_lines:
        decls = source.decls.copy()
        for i, d in enumerate(decls):
            if isinstance(d, DNamespace) and d.name == m.ns:
                decls[i] = DNamespace(d.name, d.exported, top_lines + [DBlank()] + d.decls)
                break
        source.decls = decls
    if unit:
        header.decls = in_full(header.decls)
    return TwoFiles(header, source)


# -- a function's locals -----------------------------------------------------------------------


def skip_digits(s: str, i: int) -> int:
    while i < len(s) and "0" <= s[i] <= "9":
        i += 1
    return i


def plain_name(name: str) -> str | None:
    """The name a local of the compiler's goes by: without the prefix and the place in its name; None for the program's."""
    if name.startswith("snk_held_"):
        return "held"
    if not name.startswith("snk_h_"):
        return None
    s = name.removeprefix("snk_h_").removeprefix("v_")
    n = len(s)
    # the last _<line>_<column>, at the end or before a word
    for i in range(n - 1, -1, -1):
        if s[i] == "_":
            a = skip_digits(s, i + 1)
            if a > i + 1 and a < n and s[a] == "_":
                b = skip_digits(s, a + 1)
                if b > a + 1 and (b == n or (b + 1 < n and s[b] == "_" and not "0" <= s[b + 1] <= "9")):
                    return s[:i] + s[b:]
    return s


# what no local may be called, whatever the function has: what the macros of snakehead/check.hpp name
KEPT_NAMES: Final[set[str]] = {"state", "out", "py", "snk", "snakehead", "std"}


class Hidden:
    """The locals of a function that the compiler named, in the order of their declarations."""

    def __init__(self, f: Func) -> None:
        self.names: list[str] = []
        # (a constructor's member may have the parameter's name)
        self.inits = [m.name for m in f.inits]
        for p in f.params:
            p = p.split("=")[0].strip() if "=" in p else p
            k = p.rfind(" ")
            if k >= 0:
                self.add(p[k + 1 :])
        self.block(f.body)

    def add(self, name: str) -> None:
        name = name.strip()
        if name.startswith("snk_h") and plain_name(name) is not None and name not in self.names and name not in self.inits:
            self.names.append(name)

    def bound(self, name: str) -> None:
        if name.startswith("["):
            for part in name[1:-1].split(","):
                self.add(part)
        else:
            self.add(name)

    def block(self, body: list[Stmt]) -> None:
        for x in body:
            self.stmt(x)

    def stmt(self, x: Stmt) -> None:
        match x.st:
            case DeclS(_, name, _):
                self.bound(name)
            case ForEach(_, name, _, body):
                self.bound(name)
                self.block(body)
            case For(var_type, name, _, _, _, body):
                if var_type is not None:
                    self.add(name)
                self.block(body)
            case If(_, a, b):
                self.block(a)
                self.block(b)
            case Check(_, s):
                self.stmt(s)
            case While(_, body) | Switch(_, body) | Block(body):
                self.block(body)
            case TryGuard(body, clauses, otherwise, finally_):
                for h in clauses:
                    if h.name is not None:
                        self.add(h.name)
                self.block(body)
                for h in clauses:
                    self.block(h.body)
                self.block(otherwise if otherwise is not None else [])
                self.block(finally_ if finally_ is not None else [])
            case WithGuard(_, _, as_name, a, b, _):
                if as_name is not None:
                    self.add(as_name)
                self.block(a)
                self.block(b)
            case _:
                pass


def name_locals(f: Func) -> dict[str, str]:
    """The new names of the locals of f (its parameters too)."""
    hidden = Hidden(f).names
    out: dict[str, str] = {}
    if not hidden:
        return out
    found = Found()
    found.func(f, True)
    taken = found.free | found.runtime | KEPT_NAMES | SHORT_TYPES
    for n in hidden:
        base = plain_name(n)
        if base is None or base == "" or "0" <= base[0] <= "9" or "__" in base or is_cpp_keyword(base):
            continue
        x = base
        i = 1
        while x in taken:
            i += 1
            x = f"{base}{'' if base.endswith('_') else '_'}{i}"
        taken.add(x)
        out[n] = x
    return out
