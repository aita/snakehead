# SPDX-License-Identifier: MIT
"""What dynamic code's module goes through before its names are declared (compiler/ocaml/src/semantic/dynamic.ml): each step takes
the module's statements and gives them.

- `P = namedtuple("P", "x y")` is a class statement, and a NamedTuple's class has CPython's _fields and _make, and a
  __repr__ where a field may be anything;
- an Enum's class derives from stdlib/_enum.py's, and its members are objects made after it, held as class attributes are;
- a built-in function read as a value (key=len) is stdlib/_dyn_builtins.py's;
- a parameter's default that is no literal is held in a variable beside the def, which the function reads."""

from __future__ import annotations

from syntax.ast_map import Mapper, map_block
from syntax.ast_names import Names, add_all, assigned_names
from syntax.ast_walk import children, target_names
from syntax.ctxmgr import is_doc
from syntax.dynamic_enums import OF_FLAGS, FlagsByName, is_made, is_method, small_int
from syntax.dynamic_forms import Bound, binds_top, hidden_builtin
from syntax.dynamic_methods import word
from syntax.made import CLASS_ATTR, DEFAULT, made
from syntax.pyast import (
    NO_LOC,
    Alias,
    AnnAssign,
    Arg,
    Arguments,
    Assign,
    Attribute,
    BinOp,
    Call,
    ClassDef,
    Compare,
    Comprehension,
    Constant,
    Dict,
    DictComp,
    Expr,
    ExprDesc,
    ExprStmt,
    For,
    FunctionDef,
    GeneratorExp,
    Handler,
    If,
    Import,
    ImportFrom,
    JoinedStr,
    Keyword,
    Lambda,
    List,
    ListComp,
    Loc,
    Name,
    Return,
    Set,
    SetComp,
    Simple,
    SourceError,
    Starred,
    Stmt,
    StmtDesc,
    Subscript,
    Try,
    Tuple,
    UnaryOp,
    While,
    With,
    YieldFrom,
    name_expr,
)

KEYWORDS = (
    "False None True and as assert async await break class continue def del elif else except finally for from global if "
    "import in is lambda nonlocal not or pass raise return try while with yield"
).split(" ")
OWN_ENUMS = ["Enum", "IntEnum", "StrEnum", "Flag", "IntFlag"]  # stdlib/_enum.py's and stdlib/_flags.py's
MARKS = ["member", "nonmember", "property"]  # what the class statement's reader takes the place of
ENUM_MODULE = "_enum"
ENUM_HOOKS = ["__init_subclass__", "__set_name__"]
MEMBERS = "__members__"
MEMBER_CALL = "<member>"
MADE_BASE = "<namedtuple>"  # the base of what a namedtuple() call makes, until it is a NamedTuple
BUILT_INS_MODULE = "_dyn_builtins"
BUILT_INS = (
    "abs all any bin callable chr divmod getattr hasattr hash hex id isinstance iter len max min next oct ord pow print "
    "repr round setattr sorted sum"
).split(" ")
# those that are types, each by a value of its own
TYPES = "tuple list dict str int float bool".split(" ")
# what `max = max` is asked of (own_built_ins)
OWN_BUILT_INS = (
    "abs all any ascii bin bool bytearray bytes callable chr dict dir divmod enumerate filter float format frozenset getattr "
    "hasattr hash hex id input int isinstance issubclass iter len list map max min next object oct open ord pow print range "
    "repr reversed round set setattr slice sorted str sum tuple type vars zip"
).split(" ")
# the special methods that may be given as a class attribute, by how many parameters each has after self; and those that may not
SPECIAL = [
    (
        "str repr len hash bool iter next enter neg pos invert abs int float index reversed trunc floor ceil bytes fspath"
    ).split(" "),
    "eq ne lt le gt ge contains getitem delitem format divmod rdivmod".split(" "),
    ["setitem"],
    ["exit"],
]
BINARY = "add sub mul matmul truediv floordiv mod pow lshift rshift and or xor".split(" ")
NOT_GIVEN = (
    "init new post_init getattr getattribute setattr delattr del init_subclass set_name class_getitem get set delete round "
    "missing copy deepcopy"
).split(" ")
BIND_NAME = "_dyn_bind"
BIND_KEYWORD = "<bind>"
DELEGATE_NAME = "_dyn_delegate"  # its delegate_, for a `yield from`
FROM_NAME = "<yield from>"
VARS_NAME = "_dyn_vars_of"  # vars(x) and x.__dict__: stdlib/_dyn_vars.py's object_dict
VARS_SORTED_NAME = "_dyn_vars_to_sort"
FIELD_VALUE = "_snk_field_value"  # stdlib/_dyn_cell.py's: a dataclass's computed default value is refused where its class has no hash
OMITTED = "$omitted"  # stands in the def for a default that is held in a variable


def any_type(loc: Loc) -> Expr:
    return name_expr("Any", loc)


def class_attr(cname: str, name: str) -> str:
    """The module variable of a class's attribute (class C: x = 1), which the VM finds by the object's class and its
    bases, so that a subclass's own value is read."""
    return made(CLASS_ATTR, [cname, name])


def class_scope(x: Expr) -> list[Loc]:
    """The places of the names that a value in a class body reads in the class's own scope: not those in a function, nor
    in a comprehension but in what its first `for` goes over, which see the module's."""
    match x.e:
        case Name():
            return [x.loc]
        case Lambda(a, _):
            return [l for d in a.defaults + [d for d in a.kw_defaults if d is not None] for l in class_scope(d)]
        case ListComp(_, gs) | SetComp(_, gs) | GeneratorExp(_, gs) | DictComp(_, _, gs):
            return class_scope(gs[0].iter) if len(gs) > 0 else []
        case _:
            return [l for y in children(x) for l in class_scope(y)]


class At:
    """Makes the nodes of one place."""

    def __init__(self, loc: Loc) -> None:
        self.loc = loc

    def e(self, d: ExprDesc) -> Expr:
        return Expr(d, self.loc)

    def s(self, d: StmtDesc) -> Stmt:
        return Stmt(d, self.loc)

    def name(self, n: str) -> Expr:
        return name_expr(n, self.loc)

    def text(self, s: str) -> Expr:
        return self.e(Constant("str", s.encode("utf-8")))

    def attribute(self, x: Expr, name: str) -> Expr:
        return self.e(Attribute(x, name))

    def call(self, f: Expr, args: list[Expr]) -> Expr:
        return self.e(Call(f, args, []))

    def assign(self, n: str, value: Expr) -> Stmt:
        return self.s(Assign([self.name(n)], value))

    def method(self, name: str, args: list[str], body: list[Stmt], decorators: list[Expr]) -> Stmt:
        params = Arguments([], [Arg(n, None, self.loc) for n in args], None, [], [], None, [])
        return self.s(FunctionDef(name, params, body, decorators, None, [], False))


def shown(a: Alias) -> str:
    return a.name if a.asname is None else a.asname


def text_of(x: Expr) -> str | None:
    match x.e:
        case Constant("str", text):
            return text.decode("utf-8")
        case _:
            return None


# -- named tuples -----------------------------------------------------------------------------------------------------


def bad_namedtuple(at: Loc) -> SourceError:
    what = "namedtuple() takes the name it is assigned to and its fields' names, both written here, and defaults="
    return SourceError(at, what)


def field_names(x: Expr) -> list[str]:
    match x.e:
        case Constant("str", text):
            spaced = text.decode("utf-8").replace(",", " ").replace("\t", " ").replace("\n", " ")
            return [n for n in spaced.split(" ") if n != ""]
        case List(xs) | Tuple(xs):
            out: list[str] = []
            for y in xs:
                n = text_of(y)
                if n is None:
                    raise bad_namedtuple(y.loc)
                out.append(n)
            return out
        case _:
            raise bad_namedtuple(x.loc)


def given_defaults(kws: list[Keyword]) -> list[Expr]:
    if len(kws) == 0:
        return []
    if len(kws) == 1 and kws[0].arg == "defaults":
        match kws[0].value.e:
            case List(xs) | Tuple(xs):
                return xs
            case _:
                pass
    raise bad_namedtuple(kws[0].loc)


def makes_tuple(f: Expr, makers: Names) -> bool:
    match f.e:
        case Name(n):
            return n in makers
        case Attribute(Expr(e=Name("collections" | "_dyn_collections")), "namedtuple"):
            return True
        case _:
            return False


def made_tuple(s: Stmt, makers: Names) -> Stmt:
    """The class statement for P = namedtuple("P", fields); another statement as it is."""
    match s.s:
        case Assign([Expr(e=Name(target)) as t], Expr(e=Call(f, args, kws))) if makes_tuple(f, makers):
            at = t.loc
            if len(args) != 2:
                raise bad_namedtuple(at)
            n = text_of(args[0])
            if n is None:
                raise bad_namedtuple(at)
            if n != target:
                what = f'namedtuple("{n}", ...) assigned to {target}: another name than its own is not supported yet'
                raise SourceError(args[0].loc, what)
            names = field_names(args[1])
            defaults = given_defaults(kws)
            for i, name in enumerate(names):
                if name in names[:i]:
                    what = f"Encountered duplicate field name: '{name}' (CPython raises ValueError)"
                    raise SourceError(args[1].loc, what)
                if name in KEYWORDS:
                    what = f"Type names and field names cannot be a keyword: '{name}' (CPython raises ValueError)"
                    raise SourceError(args[1].loc, what)
            skip = len(names) - len(defaults)
            if skip < 0:
                raise SourceError(at, "Got more default values than field names (CPython raises TypeError)")
            body: list[Stmt] = []
            for i, name in enumerate(names):
                given = defaults[i - skip] if i >= skip else None
                body.append(Stmt(AnnAssign(name_expr(name, at), any_type(at), given, True), s.loc))
            if len(body) == 0:
                body.append(Stmt(Simple("Pass"), s.loc))
            return Stmt(ClassDef(target, [name_expr(MADE_BASE, at)], [], body, [], []), s.loc)
        case _:
            return s


def is_body(s: Stmt) -> bool:
    """Not `__slots__ = ()` or `pass`"""
    match s.s:
        case Assign([Expr(e=Name("__slots__"))], Expr(e=Tuple([]) | List([]))) | Simple("Pass"):
            return False
        case _:
            return True


def derived_tuple(s: Stmt, makers: Names) -> Stmt:
    """class P(namedtuple("P", "x y")): the fields and its own body in one class; P = namedtuple(...) as made_tuple."""
    match s.s:
        case ClassDef(name, [Expr(e=Call(f, args, kws), loc=loc)], keywords, body, decorators, params) if (
            len(args) > 0 and makes_tuple(f, makers)
        ):
            named = Expr(Constant("str", name.encode("utf-8")), loc)
            call = Expr(Call(f, [named] + args[1:], kws), loc)
            made = made_tuple(Stmt(Assign([name_expr(name, loc)], call), s.loc), makers)
            match made.s:
                case ClassDef(bases=bases, body=given):
                    fields: list[Stmt] = []
                    for i, b in enumerate([b for b in given if is_body(b)]):
                        at = b.loc
                        fields.append(Stmt(b.s, Loc(at.line, at.col + i + 1, at.end_line, at.end_col)))
                    own = [b for b in body if is_body(b)]
                    if len(own) == 0 and len(fields) == 0:
                        own = given
                    elif len(own) > 0 and is_doc(own[0]):
                        own = [own[0]] + fields + own[1:]
                    else:
                        own = fields + own
                    return Stmt(ClassDef(name, bases, keywords, own, decorators, params), s.loc)
                case _:
                    return s
        case _:
            return made_tuple(s, makers)


def tuple_members(c: ClassDef, fields: list[tuple[str, Expr]], loc: Loc) -> list[Stmt]:
    """What a NamedTuple's class gets beside its own: _fields, _make and, where a field may be anything, __repr__."""
    m = At(loc)
    names = [m.text(n) for n, _ in fields]
    again = m.call(m.name("made"), [m.e(Starred(m.name("iterable")))])
    make = [m.assign("made", m.name("cls")), m.s(Return(again))]
    out = [
        m.assign("_fields", m.e(Tuple(names))),
        m.method("_make", ["cls", "iterable"], make, [m.name("classmethod")]),
    ]
    if all(is_plain(a) for _, a in fields) or any(is_def(s, "__repr__") for s in c.body):
        return out
    text = m.attribute(m.call(m.name("type"), [m.name("self")]), "__name__")
    for i, (n, _) in enumerate(fields):
        text = m.e(BinOp(text, "Add", m.text(("(" if i == 0 else ", ") + n + "=")))
        text = m.e(BinOp(text, "Add", m.call(m.name("repr"), [m.attribute(m.name("self"), n)])))
    text = m.e(BinOp(text, "Add", m.text(")")))
    out.append(m.method("__repr__", ["self"], [m.s(Return(text))], []))
    return out


def is_plain(a: Expr) -> bool:
    match a.e:
        case Name("int" | "float" | "str" | "bool" | "bytes"):
            return True
        case _:
            return False


def is_def(s: Stmt, name: str) -> bool:
    match s.s:
        case FunctionDef(n):
            return n == name
        case _:
            return False


def named_tuples(ss: list[Stmt]) -> tuple[list[Stmt], bool]:
    """The module with its NamedTuples so, and whether a namedtuple() call is among them."""
    makers: Names = {}
    typed = False
    body: list[Stmt] = []
    for s in ss:
        match s.s:
            case ImportFrom("typing", names, 0) if any(a.name == "NamedTuple" for a in names):
                typed = True
                body.append(s)
            case ImportFrom("collections", names, 0) if any(a.name == "namedtuple" for a in names):
                add_all(makers, [shown(a) for a in names if a.name == "namedtuple"])
                rest = [a for a in names if a.name != "namedtuple"]
                body.append(Stmt(Simple("Pass") if len(rest) == 0 else ImportFrom("collections", rest, 0), s.loc))
            case _:
                body.append(s)
    out: list[Stmt] = []
    any_made = False
    for given in body:
        s = derived_tuple(given, makers)
        match s.s:
            case ClassDef(name, [Expr(e=Name(base)) as b], keywords, inside, decorators, params) as c if (
                base == MADE_BASE or (typed and base == "NamedTuple")
            ):
                any_made = any_made or base == MADE_BASE
                more = tuple_members(c, tuple_fields(inside), b.loc)
                bases = [name_expr("NamedTuple", b.loc)]
                out.append(Stmt(ClassDef(name, bases, keywords, inside + more, decorators, params), s.loc))
            case _:
                out.append(s)
    return (out, any_made)


def tuple_fields(ss: list[Stmt]) -> list[tuple[str, Expr]]:
    out: list[tuple[str, Expr]] = []
    for s in ss:
        match s.s:
            case AnnAssign(Expr(e=Name(n)) as t, a):
                if n.startswith("_"):
                    what = f"Field names cannot start with an underscore: '{n}' (CPython raises ValueError)"
                    raise SourceError(t.loc, what)
                out.append((n, a))
            case _:
                pass
    return out


# -- Enums --------------------------------------------------------------------------------------------------------------


MADE_AUTO = "<auto>"  # MADE_AUTO(start): the value of a member that a call names without one


def bad_enum(at: Loc) -> SourceError:
    what = "an Enum made by a call takes the name it is assigned to and its members' names, both written here, and start="
    return SourceError(at, what)


def only_literals(x: Expr) -> bool:
    match x.e:
        case Constant():
            return True
        case UnaryOp(_, y):
            return only_literals(y)
        case Tuple(xs) | List(xs):
            return all(only_literals(y) for y in xs)
        case _:
            return False


def is_member_name(n: str) -> bool:
    if n == "" or n == "mro" or n.startswith("__") or n[0] in "0123456789" or (n[0] == "_" and n[-1] == "_"):
        return False
    return all(c == "_" or ord(c) >= 128 or (c.isalnum() and c.isascii()) for c in n)


def made_members(at: Loc, more: list[Expr], kws: list[Keyword]) -> list[tuple[str, Expr, Expr]]:
    """Each member that a call names, where its name is, and its value."""
    start = At(at).e(Constant("int", b"1"))
    names = more[0] if len(more) == 1 else None
    for k in kws:
        match k.value.e:
            case Constant("int", _) if k.arg == "start":
                start = k.value
            case _ if k.arg == "names" and len(more) == 0:
                names = k.value
            case _:
                raise bad_enum(k.loc)
    if names is None:
        raise bad_enum(at)
    out: list[tuple[str, Expr, Expr]] = []

    def add(n: str | None, x: Expr, value: Expr | None) -> None:
        if n is None:
            raise bad_enum(x.loc)
        if value is None:
            m = At(x.loc)
            value = m.call(m.name(MADE_AUTO), [start])
        elif not only_literals(value):  # (read in the module, where the class body's names are its members)
            raise bad_enum(value.loc)
        out.append((n, x, value))

    match names.e:
        case Constant("str", text):
            spaced = text.decode("utf-8").replace(",", " ").replace("\t", " ").replace("\n", " ")
            for n in spaced.split(" "):
                if n != "":
                    add(n, names, None)
        case List([Expr(e=List() | Tuple()), *_] as xs) | Tuple([Expr(e=List() | Tuple()), *_] as xs):
            for x in xs:
                match x.e:
                    case List([named, value]) | Tuple([named, value]):
                        add(text_of(named), named, value)
                    case _:
                        raise bad_enum(x.loc)
        case List(xs) | Tuple(xs):
            for x in xs:
                add(text_of(x), x, None)
        case Dict(keys, values) if all(k is not None for k in keys):
            for key, v in zip(keys, values):
                if key is not None:
                    add(text_of(key), key, v)
        case _:
            raise bad_enum(names.loc)
    for n, x, _ in out:
        if not is_member_name(n):
            raise SourceError(x.loc, f'"{n}" as an Enum\'s member is not supported')
    return out


class EnumInfo:
    """What is known of an Enum class so far, for those below it."""

    def __init__(self, root: str) -> None:
        self.root = root  # its root's name in stdlib/_enum.py or stdlib/_flags.py
        self.mixed: str | None = None  # the type that class C(str, Enum) names
        self.new_of: str | None = None  # the class above that has the __new__, and the __init__, as a method of another name
        self.init_of: str | None = None
        self.next = False  # whether its auto() is a _generate_next_value_ of the program's

    def is_flags(self) -> bool:
        return self.root in ["Flag", "IntFlag"]

    def below(self) -> EnumInfo:
        out = EnumInfo(self.root)
        out.mixed = self.mixed
        out.new_of = self.new_of
        out.init_of = self.init_of
        out.next = self.next
        return out


class Enums:
    """The Enum classes of a module so far, by what it calls them."""

    def __init__(self) -> None:
        self.names: dict[str, str] = {}  # what it imports of enum, by the names it has there
        self.modules: Names = {}  # what `import enum` is
        self.known: dict[str, EnumInfo] = {}  # its own
        self.has_members: Names = {}
        self.functions: Names = {}
        self.mixed: dict[str, str] = {}

    def home(self, name: str) -> str:
        if name in OF_FLAGS:
            return "_flags"
        if name in OWN_ENUMS or name == "unique":
            return ENUM_MODULE
        return "" if name in MARKS else "enum"

    def imports(self, ss: list[Stmt]) -> list[Stmt]:
        """The imports of Enum as stdlib/_enum.py's and stdlib/_flags.py's."""
        out: list[Stmt] = []
        for s in ss:
            match s.s:
                case ImportFrom("enum", names, 0):
                    for a in names:
                        self.names[shown(a)] = a.name
                    for m in ["enum", ENUM_MODULE, "_flags"]:
                        given = [a for a in names if self.home(a.name) == m]
                        if len(given) > 0:
                            out.append(Stmt(ImportFrom(m, given, 0), s.loc))
                case Import(names) if any(a.name == "enum" for a in names):
                    others = [a for a in names if a.name != "enum"]
                    if len(others) > 0:
                        out.append(Stmt(Import(others), s.loc))
                    for a in names:
                        if a.name == "enum":
                            self.modules[shown(a)] = True
                            out.append(Stmt(Import([Alias(ENUM_MODULE, shown(a), a.loc)]), s.loc))
                case _:
                    out.append(s)
        return out

    def of_enum(self, x: Expr) -> str:
        """The name in the module enum of what x is, "" where it is none."""
        match x.e:
            case Name(n):
                return self.names.get(n, "")
            case Attribute(Expr(e=Name(m)), k) if m in self.modules:
                return k
            case _:
                return ""

    def base(self, b: Expr) -> EnumInfo | None:
        match b.e:
            case Name(n) if n in self.known:
                return self.known[n]
            case _:
                k = self.of_enum(b)
                return EnumInfo(k) if k in OWN_ENUMS else None

    def module(self, ss: list[Stmt]) -> list[Stmt]:
        flags = FlagsByName(ss)
        body = self.imports(flags.module(ss))
        if len(self.names) == 0 and len(self.modules) == 0:
            return body
        self.mixed = flags.mixed
        for s in body:
            match s.s:
                case FunctionDef(name):
                    self.functions[name] = True
                case _:
                    pass
        out: list[Stmt] = []
        for given in body:
            s = self.called(given)
            match s.s:
                case ClassDef() as c if any(self.base(b) is not None for b in c.bases):
                    out.extend(self.enum(c, s.loc))
                case _:
                    out.append(s)
        return out

    def memberless(self, f: Expr) -> bool:
        if self.base(f) is None:
            return False
        match f.e:
            case Name(n):
                return n not in self.has_members
            case _:
                return True

    def called(self, s: Stmt) -> Stmt:
        """The class statement for E = Enum("E", names); another statement as it is."""
        match s.s:
            case Assign([Expr(e=Name(target)) as t], Expr(e=Call(f, [Expr(e=Constant("str", text)) as first, *more], kws))):
                if (len(more) == 0 and len(kws) == 0) or not self.memberless(f):
                    return s
                n = text.decode("utf-8")
                if n != target:
                    what = f'Enum("{n}", ...) assigned to {target}: another name than its own is not supported yet'
                    raise SourceError(first.loc, what)
                body = [Stmt(Assign([name_expr(m, x.loc)], v), x.loc) for m, x, v in made_members(t.loc, more, kws)]
                if len(body) == 0:
                    body.append(Stmt(Simple("Pass"), s.loc))
                return Stmt(ClassDef(target, [f], [], body, [], []), s.loc)
            case _:
                return s

    def enum(self, c: ClassDef, loc: Loc) -> list[Stmt]:
        for b in c.bases:
            match b.e:
                case Name(n) if n in self.has_members:
                    what = f"<enum '{c.name}'> cannot extend <enum '{n}'> (CPython raises TypeError)"
                    raise SourceError(b.loc, what)
                case _:
                    pass
        above = self.base(c.bases[0])
        if len(c.bases) > 1 or above is None:
            raise SourceError(loc, "an Enum with another base class is not supported yet")
        info = above.below()
        if c.name in self.mixed:
            info.mixed = self.mixed[c.name]
        e = EnumClass(self, c, loc, info)
        out = e.module()
        self.known[c.name] = info
        if any(kind == "member" for kind, _, _, _ in e.made):
            self.has_members[c.name] = True
        return out


class EnumClass:
    """The statements of an Enum's class. A member is made of the value v written for it so:

        C.RED = C._add_(C.__members__, <member>(C, "RED", v))              the plain one
        C.RED = C._add_(..., C._made_("RED", v, C._new_C, C._init_C))      one with a __new__, a class method then, or an __init__

    and of a Flag with _add_flag_, which has C._flags_ too. The values as they are written stand in C._raw_, where auto() or another
    member's value reads them; _as_ gives an int's or a str's member the value of that type."""

    def __init__(self, enums: Enums, c: ClassDef, loc: Loc, info: EnumInfo) -> None:
        self.enums = enums
        self.c = c
        self.loc = loc
        self.info = info
        self.name = c.name
        self.scope: list[Loc] = []
        self.making = ""  # the member whose value is written
        self.order: Expr | None = None  # what _order_ is, and the place of its statement
        self.made: list[tuple[str, str, Expr, Loc]] = []  # a "member", an "attribute" that is none, an "ignored" name
        self.rest: list[Stmt] = []  # what stays in the class
        self.attributes: Names = {}
        self.given: dict[str, int] = {}  # the names so far: a member by its number, another by what follows it
        self.count = 0
        self.several = 0
        self.first = ""  # the first parameter of the method that is read
        self.ignored: Names = {}

    def has(self, n: str) -> bool:
        return any(binds_top(s) == n for s in self.c.body)

    def names_of_ignored(self) -> None:
        what = "_ignore_ takes the names, written out"
        for s in self.c.body:
            match s.s:
                case Assign([Expr(e=Name("_ignore_"))], v):
                    match v.e:
                        case Constant("str", text):
                            add_all(self.ignored, [n for n in text.decode("utf-8").replace(",", " ").split(" ") if n != ""])
                        case List(xs) | Tuple(xs):
                            for x in reversed(xs):
                                n = text_of(x)
                                if n is None:
                                    raise SourceError(x.loc, what)
                                self.ignored[n] = True
                        case _:
                            raise SourceError(v.loc, what)
                case _:
                    pass

    def is_member(self, n: str) -> bool:
        """Not _sunder_, __dunder__ and what the class makes private: `__x`."""
        if len(n) > 2 and n.startswith("_") and n.endswith("_"):
            return False
        return not (n.startswith("__") or n.startswith(f"_{self.name}__"))

    def is_method(self, x: Expr) -> bool:
        marks: list[Expr] = []
        match x.e:
            case Call(f, [_], []) if self.enums.of_enum(f) in ["member", "nonmember"]:
                marks.append(f)
            case _:
                pass
        return is_method(x, self.enums.functions, marks)

    def is_known(self, n: str) -> bool:
        return any(m == n for _, m, _, _ in self.made)

    def reads(self, v: Expr) -> bool:
        """Whether the value reads a name that the body has given."""
        own = class_scope(v)
        return any(n.loc in own and self.is_known(n.e.id) for n in names_in(v) if isinstance(n.e, Name))

    def member(self, n: str, v: Expr, loc: Loc) -> None:
        if n in self.ignored:
            self.made.append(("ignored", n, v, loc))
            return
        match v.e:
            case Call(f, [x], []) if self.enums.of_enum(f) == "nonmember":
                self.made.append(("attribute", n, x, loc))
            case Call(f, [x], []) if self.enums.of_enum(f) == "member":
                if is_made(x):
                    raise SourceError(loc, f"a method as an Enum's member ({n}) is not supported yet")
                self.made.append(("member", n, x, loc))
            case Name(other) if not self.is_known(other):  # (a function is a method, as CPython sees by its __get__)
                self.made.append(("member", n, self.hook(At(loc), "_checked_", [v]), loc))
            case Attribute():
                self.made.append(("member", n, self.hook(At(loc), "_checked_", [v]), loc))
            case _:
                self.made.append(("member", n, v, loc))

    def var(self, m: At, n: str) -> Expr:
        return m.name(class_attr(self.name, n))

    def hook(self, m: At, n: str, args: list[Expr]) -> Expr:
        return m.call(m.attribute(m.name(self.name), n), args)

    def number(self, m: At, n: int) -> Expr:
        return m.e(Constant("int", str(n).encode("ascii")))

    def stmt(self, s: Stmt) -> None:
        """A statement of the class: a member is made after it."""
        match s.s:
            case Assign([Expr(e=Name("_ignore_"))], _):
                pass
            case Assign([Expr(e=Name(n))], v) if self.is_member(n) and not self.is_method(v):
                self.member(n, v, s.loc)
            case AnnAssign(Expr(e=Name(n)), _, given) if given is not None and self.is_member(n) and not self.is_method(given):
                self.member(n, given, s.loc)
            case Assign([Expr(e=Name("_order_"))], v):
                self.order = v
            case Assign([Expr(e=Name(n))], v):
                if n.startswith("_") and n.endswith("_") and not n.startswith("__"):
                    raise SourceError(s.loc, f"{n} in an Enum is not supported yet")
                if self.reads(v):
                    self.made.append(("attribute", n, v, s.loc))
                else:
                    self.rest.append(s)
            case Assign(targets, v):
                self.targets(targets, v, s.loc)
            case FunctionDef(name) if name in ENUM_HOOKS:
                raise SourceError(s.loc, f"{name} in an Enum is not supported yet")
            case FunctionDef() as f:
                self.rest.append(self.method(f, s))
            case _:
                self.rest.append(s)

    def target_name(self, t: Expr) -> str:
        match t.e:
            case Name(n) if self.is_member(n):
                return n
            case _:
                raise SourceError(t.loc, "an Enum's member is given its value as NAME = value")

    def targets(self, targets: list[Expr], given: Expr, loc: Loc) -> None:
        """A = B = 1; A, B = 1, 2; A, B = range(2)."""
        first = ""
        for k, t in enumerate(targets):
            m = At(right_of(loc, k))
            v = m.name(first) if first != "" else given
            match t.e:
                case Name():
                    n = self.target_name(t)
                    if first == "":
                        first = n
                    self.member(n, v, m.loc)
                case Tuple(ts) | List(ts):
                    names = [self.target_name(x) for x in ts]
                    if first == "" and self.each(names, v, loc, k):
                        continue
                    self.several += 1
                    whole = f"_snk_several{self.several}"
                    self.made.append(("ignored", whole, self.hook(m, "_items_", [v, self.number(m, len(names))]), m.loc))
                    for j, n in enumerate(names):
                        at = At(right_of(loc, k + j))
                        self.member(n, at.e(Subscript(at.name(whole), self.number(at, j))), at.loc)
                case _:
                    self.target_name(t)

    def each(self, names: list[str], v: Expr, loc: Loc, k: int) -> bool:
        """Whether the values are written out, one for each name: then each is one member's."""
        match v.e:
            case Tuple(vs) | List(vs) if len(vs) == len(names) and not any(isinstance(x.e, Starred) for x in vs):
                for j, n in enumerate(names):
                    self.member(n, vs[j], right_of(loc, k + j))
                return True
            case _:
                return False

    def method(self, f: FunctionDef, s: Stmt) -> Stmt:
        at = At(Loc(s.loc.line, s.loc.col, s.loc.line, s.loc.col))
        a = f.args
        params = a.posonlyargs + a.args
        name, decorators = f.name, f.decorators
        if name == "_generate_next_value_":
            if any(kind == "member" for kind, _, _, _ in self.made):
                raise SourceError(s.loc, "_generate_next_value_ must be defined before members (CPython raises TypeError)")
            if len(decorators) == 0:
                decorators = [at.name("staticmethod")]
        elif name == "__new__" or name == "__init__":
            if len(params) == 0:
                raise SourceError(s.loc, "__new__ takes cls" if name == "__new__" else "__init__ takes self")
            self.first = params[0].name
            read = map_block(self.new_call if name == "__new__" else self.init_call, [s])[0]
            match read.s:
                case FunctionDef() as g:
                    f = g
                case _:
                    pass
            decorators = f.decorators
            if name == "__new__":
                name = "_new_" + word(self.name)
                decorators = [at.name("classmethod")]
            else:
                name = "_init_" + word(self.name)
        else:  # (enum.property: what it does beside the built-in one is for a member of its name)
            decorators = [name_expr("property", d.loc) if self.enums.of_enum(d) == "property" else d for d in decorators]
        return Stmt(FunctionDef(name, f.args, f.body, decorators, f.returns, f.type_params, f.is_async), s.loc)

    def new_call(self, x: Expr) -> Expr:
        """object.__new__(cls) in the __new__."""
        match x.e:
            case Call(Expr(e=Attribute(o, "__new__")) as f, [Expr(e=Name(k)), *args], kws) if k == self.first:
                name = ""
                match o.e:
                    case Call(Expr(e=Name("super"))):
                        if self.info.new_of is None:
                            raise SourceError(x.loc, self.own_new())
                        name = "_new_" + word(self.info.new_of)
                    case Name(b) if b in self.enums.known and self.enums.known[b].new_of is not None:
                        name = "_new_" + word(self.enums.known[b].new_of or "")
                    case Name("object" | "int" | "str"):
                        name = "_blank_"
                    case _:
                        return x
                return Expr(Call(Expr(Attribute(name_expr(self.first, o.loc), name), f.loc), args, kws), x.loc)
            case _:
                return x

    def own_new(self) -> str:
        kind = {"StrEnum": "str", "IntEnum": "int", "IntFlag": "int"}.get(self.info.root, "object")
        more = "" if self.info.root in ["Enum", "Flag"] else ", value"
        what = "super().__new__() is Enum's own, which looks a member up (CPython raises an error here): make the object with"
        return f"{what} {kind}.__new__(cls{more})"

    def init_call(self, x: Expr) -> Expr:
        """super().__init__() and B.__init__(self) in the __init__."""
        match x.e:
            case Call(Expr(e=Attribute(Expr(e=Call(Expr(e=Name("super")))) as o, "__init__")) as f, args, kws):
                above = self.info.init_of
                if above is None:  # (Enum's own does nothing)
                    return Expr(Constant("None", b""), x.loc)
                up = Expr(Attribute(name_expr(self.first, o.loc), "_init_" + word(above)), f.loc)
                return Expr(Call(up, args, kws), x.loc)
            case Call(Expr(e=Attribute(Expr(e=Name(k)) as o, "__init__")) as f, args, kws) if k in self.enums.known:
                above = self.enums.known[k].init_of
                if above is None:
                    return x
                return Expr(Call(Expr(Attribute(o, "_init_" + word(above)), f.loc), args, kws), x.loc)
            case _:
                return x

    def typed(self, v: Expr) -> Expr | None:
        """The value that the type makes of v, where that needs no call."""
        root = self.info.root
        ints = root in ["IntEnum", "Flag", "IntFlag"]
        match v.e:
            case Constant("int", text) if self.info.mixed == "str":
                n = small_int(text)
                return None if n is None else Expr(Constant("str", str(n).encode("ascii")), v.loc)
            case Constant("bool", text) if self.info.mixed == "str":
                return Expr(Constant("str", b"True" if text == b"1" else b"False"), v.loc)
            case Constant("str", _) if root == "StrEnum":
                return v
            case Constant("int", _) | UnaryOp("USub", Expr(e=Constant("int", _))) if ints:
                return v
            case _:
                return v if root in ["Enum", "Flag"] else None

    def is_auto(self, x: Expr) -> bool:
        match x.e:
            case Call(f, [], []):
                return self.enums.of_enum(f) == "auto"
            case Call(Expr(e=Name(n)), [_], []):
                return n == MADE_AUTO
            case _:
                return False

    def uses_raw(self) -> bool:
        members = {n: True for kind, n, _, _ in self.made if kind == "member"}
        for _, _, v, _ in self.made:
            own = class_scope(v)
            for x in names_in(v):
                match x.e:
                    case Name(n):
                        if n in members and x.loc in own:
                            return True
                    case _:
                        if self.is_auto(x):
                            return True
        return False

    def value(self, x: Expr) -> Expr:
        m = At(x.loc)
        match x.e:
            case Name(n) if x.loc in self.scope and n in self.given:
                k = self.given[n]
                if k >= 0:
                    return m.e(Subscript(self.var(m, "_raw_"), self.number(m, k)))
                return self.var(m, n if k == ATTRIBUTE else "_snk_ignored_" + n)
            case Name(n) if x.loc in self.scope and n in self.attributes:
                return self.var(m, n)
            case Call(_, args) if self.is_auto(x):
                start = args[0] if len(args) > 0 else self.number(m, 1)
                name = m.text(self.making)
                raw = self.var(m, "_raw_")
                if self.info.next:
                    values = m.call(m.name(hidden_builtin("list")), [raw])
                    return self.hook(m, "_generate_next_value_", [name, start, self.number(m, self.count), values])
                return self.hook(m, "_auto_" if self.info.mixed is None else "_count_", [raw, name, start])
            case _:
                return x

    def one(self, kind: str, n: str, given: Expr, loc: Loc, raw: bool) -> list[Stmt]:
        self.making = n
        self.scope = class_scope(given)
        v = Mapper(self.value).expr(given)
        m = At(loc)
        var = class_attr(self.name, n)
        if kind == "attribute":
            self.given[n] = ATTRIBUTE
            return [m.assign(var, v)]
        if kind == "ignored":
            self.given[n] = IGNORED
            return [m.assign(class_attr(self.name, "_snk_ignored_" + n), v)]
        if n == "mro":
            raise SourceError(loc, "invalid enum member name(s) 'mro' (CPython raises ValueError)")
        if n in ["name", "value"]:
            raise SourceError(loc, f"an Enum's member called {n} is not supported in dynamic code yet")
        if n in self.given:
            what = f"'{n}' already defined as a member of {self.name} (CPython raises TypeError)"
            raise SourceError(loc, what)
        self.given[n] = self.count
        self.count += 1
        held = m.name(var) if raw else v
        out: list[Stmt] = []
        if raw:
            out.append(m.assign(var, v))
            out.append(m.s(ExprStmt(m.call(m.attribute(self.var(m, "_raw_"), "append"), [held]))))
        if self.info.new_of is not None or self.info.init_of is not None:
            new = self.of_class(m, "_new_", self.info.new_of)
            init = self.of_class(m, "_init_", self.info.init_of)
            member = self.hook(m, "_made_", [m.text(n), held, new, init])
        else:
            member = m.call(m.name(MEMBER_CALL), [m.name(self.name), m.text(n), self.of_type(m, v, held)])
        args = [self.var(m, MEMBERS), member]
        if self.info.is_flags():
            args.insert(1, self.var(m, "_flags_"))
        added = self.hook(m, "_add_flag_" if self.info.is_flags() else "_add_", args)
        if raw or self.info.new_of is not None or self.info.init_of is not None:
            out.append(m.assign(var, added))
        else:
            # (the member is an object of the class, which nothing else gives the variable: _add_ gives an Any)
            out.append(m.s(AnnAssign(m.name(var), m.name(self.name), added, True)))
        return out

    def of_class(self, m: At, prefix: str, cname: str | None) -> Expr:
        return m.attribute(m.name(self.name), prefix + ("plain_" if cname is None else word(cname)))

    def of_type(self, m: At, v: Expr, held: Expr) -> Expr:
        t = self.typed(v)
        if t is None:
            return self.hook(m, "_as_" if self.info.mixed is None else "_as_any_", [held])
        return held if self.info.root in ["Enum", "Flag"] else t

    def is_check(self, d: Expr) -> bool:
        match d.e:
            case Call(f):
                return self.enums.of_enum(f) in ["unique", "verify"]
            case _:
                return self.enums.of_enum(d) in ["unique", "verify"]

    def new_flags(self, m: At, boundary: Expr | None) -> Expr:
        if boundary is None:
            boundary = m.e(Constant("None", b""))
            match self.c.bases[0].e:
                case Name(b) if b in self.enums.known:
                    boundary = m.attribute(m.name(class_attr(b, "_flags_")), "boundary")
                case _:
                    pass
        return self.hook(m, "_new_flags_", [boundary])

    def module(self) -> list[Stmt]:
        c = self.c
        info = self.info
        given = [k.value for k in c.keywords if k.arg == "boundary"]
        if len(given) > 0 and not info.is_flags():
            raise SourceError(self.loc, "boundary= of an Enum that is no Flag is not supported")
        self.names_of_ignored()
        for s in c.body:
            self.stmt(s)
        if self.has("__new__"):
            info.new_of = c.name
        if self.has("__init__"):
            info.init_of = c.name
        info.next = info.next or self.has("_generate_next_value_")
        for s in self.rest:
            match s.s:
                case Assign([Expr(e=Name(n))], _):
                    self.attributes[n] = True
                case AnnAssign(Expr(e=Name(n)), _, value) if value is not None:
                    self.attributes[n] = True
                case _:
                    pass
        raw = self.uses_raw()
        made = [s for kind, n, v, loc in self.made for s in self.one(kind, n, v, loc, raw)]
        checks = [d for d in c.decorators if self.is_check(d)]
        decorators = [d for d in c.decorators if not self.is_check(d)]
        keywords = [k for k in c.keywords if k.arg != "boundary"]
        rest = self.rest if len(self.rest) > 0 else [Stmt(Simple("Pass"), self.loc)]
        at = At(self.loc)
        end = At(Loc(self.loc.end_line, self.loc.end_col, self.loc.end_line, self.loc.end_col))
        out = [at.s(ClassDef(c.name, c.bases, keywords, rest, decorators, c.type_params))]
        out.append(at.assign(class_attr(c.name, MEMBERS), at.e(Dict([], []))))
        if raw:
            out.append(at.assign(class_attr(c.name, "_raw_"), at.e(List([]))))
        if info.is_flags():
            out.append(end.assign(class_attr(c.name, "_flags_"), self.new_flags(end, given[0] if len(given) > 0 else None)))
        out.extend(made)
        if info.is_flags() and self.count > 0:
            out.append(end.s(ExprStmt(self.hook(end, "_all_made_", [self.var(end, MEMBERS), self.var(end, "_flags_")]))))
        if self.order is not None:
            m = At(Loc(self.loc.line, self.loc.col + 1, self.loc.end_line, self.loc.end_col))  # (reported at the class statement)
            out.append(m.s(ExprStmt(self.hook(m, "_in_order_", [self.var(m, MEMBERS), self.order]))))
        for d in reversed(checks):  # (where the class has its name)
            last = At(Loc(self.loc.end_line, self.loc.end_col + 1, d.loc.end_line, d.loc.end_col))
            out.append(last.s(ExprStmt(Expr(Call(d, [last.name(c.name)], []), d.loc))))
        return out


ATTRIBUTE = -1  # what a name that is no member stands for in EnumClass.given
IGNORED = -2


def right_of(loc: Loc, k: int) -> Loc:
    return Loc(loc.line, loc.col + k, loc.end_line, loc.end_col)


def names_in(x: Expr) -> list[Expr]:
    """The names and the calls in an expression."""
    out = [y for c in children(x) for y in names_in(c)]
    match x.e:
        case Name() | Call():
            out.append(x)
        case _:
            pass
    return out


# -- `max = max` at a module's top ------------------------------------------------------------------------------------


def own_built_in(s: Stmt) -> str:
    """max of `max = max`, or ""."""
    match s.s:
        case Assign([Expr(e=Name(n))], Expr(e=Name(m))) if n == m and n in OWN_BUILT_INS:
            return n
        case _:
            return ""


def own_built_ins(ss: list[Stmt]) -> list[Stmt]:
    """`max = max` at a module's top, where nothing else binds the name: the built-in, as without the statement."""
    if all(own_built_in(s) == "" for s in ss):
        return ss
    others = [s for s in ss if own_built_in(s) == ""]
    bound = assigned_names(others)
    for s in others:
        match s.s:
            case ClassDef(name):
                bound[name] = True
            case _:
                pass
    out: list[Stmt] = []
    for s in ss:
        n = own_built_in(s)
        out.append(s if n == "" or n in bound else Stmt(Simple("Pass"), s.loc))
    return out


# -- special methods given as class attributes ------------------------------------------------------------------------


def special_attr(n: str) -> str:
    return "_snk_special_" + n


def special_params(loc: Loc, n: str) -> int:
    """How many parameters the special method takes after self; -1: any; -2: the name is no special method's."""
    if len(n) <= 4 or not n.startswith("__") or not n.endswith("__"):
        return -2
    m = n[2:-2]
    if m in NOT_GIVEN:
        raise SourceError(loc, f"{n} given as a class attribute is not supported yet: write a def")
    for i, names in enumerate(SPECIAL):
        if m in names:
            return i
    if m == "call":
        return -1
    return 1 if m in BINARY or (m[:1] in ["r", "i"] and m[1:] in BINARY) else -2


def special_def(loc: Loc, n: str) -> Stmt | None:
    """A special method given as a class attribute (__eq__ = same, __len__ = lambda self: self.n): the value is held under a
    second name, and the method is a def that calls it as the object's own."""
    k = special_params(loc, n)
    if k == -2:
        return None
    m = At(loc)
    value = m.attribute(m.name("self"), special_attr(n))
    names = [f"a{i}" for i in range(k)]
    call = Call(value, [m.name(x) for x in names], [])
    more: Arg | None = None
    keywords: Arg | None = None
    if k < 0:
        call = Call(value, [m.e(Starred(m.name("a")))], [Keyword(None, m.name("k"), loc)])
        more, keywords = Arg("a", None, loc), Arg("k", None, loc)
    params = Arguments([], [Arg(x, None, loc) for x in ["self"] + names], more, [], [], keywords, [])
    result = m.e(call)
    body = m.s(ExprStmt(result)) if n in ["__setitem__", "__delitem__"] else m.s(Return(result))
    return m.s(FunctionDef(n, params, [body], [], None, [], False))


# -- built-in functions as values ----------------------------------------------------------------------------------------


def named_vars(x: Expr) -> Expr | None:
    match x.e:
        case Call(Expr(e=Name(n)) as f, args, []) if n == VARS_NAME:
            return Expr(Call(name_expr(VARS_SORTED_NAME, f.loc), args, []), x.loc)
        case _:
            return None


def over_vars(x: Expr) -> Expr | None:
    match x.e:
        case Call(Expr(e=Attribute(o, "keys" | "items" as n)) as f, [], []):
            held = named_vars(o)
            return None if held is None else Expr(Call(Expr(Attribute(held, n), f.loc), [], []), x.loc)
        case _:
            return named_vars(x)


def runs_nothing(x: Expr) -> bool:
    match x.e:
        case Name() | Constant():
            return True
        case Tuple(xs):
            return all(runs_nothing(y) for y in xs)
        case _:
            return False


def flat_names(t: Expr) -> bool:
    match t.e:
        case Tuple(xs):
            return all(isinstance(x.e, Name) for x in xs)
        case _:
            return isinstance(t.e, Name)


def first_name(x: Expr) -> str | None:
    match x.e:
        case Name(n):
            return n
        case Tuple(xs) if len(xs) > 0:
            return first_name(xs[0])
        case _:
            return None


def sorted_items(x: Expr, g: Comprehension) -> Comprehension | None:
    n = first_name(x)
    # (no more: what an item runs, it runs in their order)
    if n is None or n != first_name(g.target) or not runs_nothing(x) or not flat_names(g.target) or len(g.ifs) > 0:
        return None
    held = over_vars(g.iter)
    return None if held is None else Comprehension(g.target, held, [])


def vars_to_sort(a: Expr) -> Expr | None:
    """What sorted() is given alone, where it goes over the names of an object's attributes, or tuples that begin with
    them: their order does not show, as no two are equal."""
    match a.e:
        case GeneratorExp(x, [g]):
            of = sorted_items(x, g)
            return None if of is None else Expr(GeneratorExp(x, [of]), a.loc)
        case ListComp(x, [g]):
            of = sorted_items(x, g)
            return None if of is None else Expr(ListComp(x, [of]), a.loc)
        case _:
            return over_vars(a)


class BuiltIns:
    """`f = max` as `f = _dyn_builtins.max_`: not where one is called, nor a name the module binds anywhere."""

    def __init__(self, known: list[str], std: bool) -> None:
        """`std`: a module of our own standard library, or a REPL's: vars() and __dict__ stay."""
        self.names = Bound()
        self.names.add(known)
        self.bound = self.names.times
        self.std = std
        self.vars = False
        self.sorts = False
        self.used = 0
        self.binds = False
        self.delegates = False
        self.named_late = False  # for the first value of a built-in's name alone (first_value)

    def one(self, x: Expr) -> Expr:
        match x.e:
            case Name(n) if n in BUILT_INS and n not in self.bound:
                self.used += 1
                return Expr(Attribute(name_expr(BUILT_INS_MODULE, x.loc), n + "_"), x.loc)
            # print(*a, **k), print(*a): the function (sys.stdout and sys.stderr are no values here)
            case Call(Expr(e=Attribute(Expr(e=Name(m)) as b, "print_")) as f, args, kws) if m == BUILT_INS_MODULE and (
                any(k.arg is None for k in kws) or any(is_starred(a) for a in args)
            ):
                files = [standard_file(k) for k in kws]
                others = [k for k, file in zip(kws, files) if file == ""]
                if len(kws) - len(others) != 1:
                    return x
                if "stderr" in files:
                    return Expr(Call(Expr(Attribute(b, "print_err_"), f.loc), args, others), x.loc)
                return Expr(Call(f, args, others), x.loc)
            # (an expression's parts come first: a callee goes back to what it was)
            case Call(Expr(e=Attribute(Expr(e=Name(m)), n)) as f, args, kws) if m == BUILT_INS_MODULE:
                self.used -= 1
                if n == "sorted_" and len(args) == 1 and len(kws) == 0:
                    alone = vars_to_sort(args[0])
                    if alone is not None:
                        self.sorts = True
                        return Expr(Call(name_expr("sorted", f.loc), [alone], []), x.loc)
                return Expr(Call(name_expr(n[:-1], f.loc), args, kws), x.loc)
            # super().m(*args) binds its arguments with the module's bind_, which the call names in a keyword of its own
            case Call(Expr(e=Attribute(Expr(e=Call(Expr(e=Name("super")))), _)) as f, args, kws) if (
                any(is_starred(a) for a in args) or any(k.arg is None for k in kws)
            ):
                self.binds = True
                return Expr(Call(f, args, kws + [Keyword(BIND_KEYWORD, name_expr(BIND_NAME, x.loc), x.loc)]), x.loc)
            case Attribute(y, "__dict__") if not self.std:
                self.vars = True
                return Expr(Call(name_expr(VARS_NAME, x.loc), [y], []), x.loc)
            case Call(Expr(e=Name("vars")) as f, [y], []) if not self.std and "vars" not in self.bound and not is_starred(y):
                self.vars = True
                return Expr(Call(name_expr(VARS_NAME, f.loc), [y], []), x.loc)
            # `yield from g`: with the module's delegate_ beside g, a name the loader reads as any other
            case YieldFrom(g):
                self.delegates = True
                both = Call(name_expr(FROM_NAME, g.loc), [g, name_expr(DELEGATE_NAME, g.loc)], [])
                return Expr(YieldFrom(Expr(both, g.loc)), x.loc)
            case _:
                return x

    def module(self, ss: list[Stmt]) -> list[Stmt]:
        self.names.block(ss)
        return map_block(self.one, ss)

    def imports(self) -> list[Stmt]:
        out: list[Stmt] = []
        if self.used > 0:
            out.append(Stmt(Import([Alias(BUILT_INS_MODULE, None, NO_LOC)]), NO_LOC))
        if self.binds:
            out.append(Stmt(ImportFrom(BUILT_INS_MODULE, [Alias("bind_", BIND_NAME, NO_LOC)], 0), NO_LOC))
        if self.vars:
            names = [Alias("object_dict", VARS_NAME, NO_LOC)]
            if self.sorts:
                names.append(Alias("attributes_to_sort", VARS_SORTED_NAME, NO_LOC))
            out.append(Stmt(ImportFrom("_dyn_vars", names, 0), NO_LOC))
        if self.delegates:
            out.append(Stmt(ImportFrom(BUILT_INS_MODULE, [Alias("delegate_", DELEGATE_NAME, NO_LOC)], 0), NO_LOC))
        if self.named_late:
            out.append(Stmt(Import([Alias(BUILT_INS_MODULE, None, NO_LOC)]), NO_LOC))
        return out


def has_first_value(n: str) -> bool:
    return n in BUILT_INS or n in TYPES


def first_value(at: Loc, n: str) -> Expr:
    """A built-in as a value, where the module's top has a variable of its name, which begins with it (early_names.py)."""
    match n:
        case "tuple":
            shown = Expr(Tuple([]), at)
        case "list":
            shown = Expr(List([]), at)
        case "dict":
            shown = Expr(Dict([], []), at)
        case "str":
            shown = Expr(Constant("str", b""), at)
        case "int":
            shown = Expr(Constant("int", b"0"), at)
        case "float":
            shown = Expr(Constant("float", b"0.0"), at)
        case "bool":
            shown = Expr(Constant("bool", b"0"), at)
        case _:
            return Expr(Attribute(name_expr(BUILT_INS_MODULE, at), n + "_"), at)
    return Expr(Call(name_expr("type", at), [shown], []), at)


def standard_file(k: Keyword) -> str:
    """Which file of sys `file=sys.stdout` gives, or ""."""
    match k.value.e:
        case Attribute(Expr(e=Name("sys")), "stdout" | "stderr" as n) if k.arg == "file":
            return n
        case _:
            return ""


def is_starred(x: Expr) -> bool:
    match x.e:
        case Starred():
            return True
        case _:
            return False


# -- defaults made when the def runs ----------------------------------------------------------------------------------


def fits_word(text: bytes) -> bool:
    """Whether an int's literal is one of 64 bits (Int64.of_string_opt)."""
    s = text.decode("utf-8").lower()
    if len(s) > 2 and s[:2] in ["0x", "0o", "0b"]:
        base = 16 if s[1] == "x" else 8 if s[1] == "o" else 2
        return int(s[2:], base) < 1 << 64
    return int(s) < 1 << 63


def is_literal(d: Expr) -> bool:
    """A default a function value keeps as it is."""
    match d.e:
        case Constant("int", text) | UnaryOp("USub", Expr(e=Constant("int", text))):
            return fits_word(text)
        case Constant("str" | "float" | "bool" | "None") | UnaryOp("USub", Expr(e=Constant("float"))):
            return True
        case _:
            return False


def reads_one(x: Expr, names: list[str]) -> bool:
    match x.e:
        case Name(n) if n in names:
            return True
        case _:
            return any(reads_one(y, names) for y in children(x))


def is_dataclass_mark(d: Expr) -> bool:
    match d.e:
        case Name("dataclass") | Attribute(_, "dataclass"):
            return True
        case Call(Expr(e=Name("dataclass") | Attribute(_, "dataclass"))):
            return True
        case _:
            return False


def is_class_var(a: Expr) -> bool:
    match a.e:
        case Subscript(Expr(e=Name("ClassVar")), _):
            return True
        case _:
            return False


def is_made_apart(d: Expr) -> bool:
    """A field's default that is not one value for every object: field(...), and a list, dict or set, CPython's error."""
    match d.e:
        case List() | Dict() | Set() | Call(Expr(e=Name("field") | Attribute(_, "field"))):
            return True
        case _:
            return False


def held_apart(ann: Expr, d: Expr | None) -> bool:
    """Whether a dataclass's field has a default that a variable holds."""
    return d is not None and not (is_literal(d) or is_made_apart(d) or is_class_var(ann))


def default_var(path: list[str], f: str, x: str) -> str:
    """`path`: the functions and the class around, the outermost first."""
    return made(DEFAULT, path + [f, x])


class Defaults:
    """`def f(x=n * 2)` as `_dyndef_f$_x = n * 2` and a def whose x is $omitted, which it fills in first thing."""

    def __init__(self) -> None:
        self.needs_field = False

    def func(
        self, path: list[str], class_names: list[str], f: FunctionDef, in_loop: bool
    ) -> tuple[list[Stmt], FunctionDef]:
        sets: list[Stmt] = []
        fills: list[Stmt] = []
        a = f.args
        positional = a.posonlyargs + a.args
        skip = len(positional) - len(a.defaults)

        def one(x: Arg, d: Expr) -> Expr:
            if x.annotation is not None or is_literal(d) or in_loop or reads_one(d, class_names):
                return d
            m = At(d.loc)
            var = default_var(path, f.name, x.name)
            sets.append(m.assign(var, d))
            test = m.e(Compare(m.name(x.name), ["Is"], [m.name(OMITTED)]))
            fills.append(m.s(If(test, [m.assign(x.name, m.name(var))], [])))
            return m.name(OMITTED)

        defaults = [one(positional[skip + i], d) for i, d in enumerate(a.defaults)]
        kw_defaults: list[Expr | None] = []
        for x, given in zip(a.kwonlyargs, a.kw_defaults):
            if given is None:
                kw_defaults.append(None)
            else:
                kw_defaults.append(one(x, given))
        args = Arguments(a.posonlyargs, a.args, a.vararg, a.kwonlyargs, kw_defaults, a.kwarg, defaults)
        # (the docstring stays first)
        doc = 1 if len(f.body) > 0 and is_doc(f.body[0]) else 0
        body = f.body[:doc] + fills + self.block(path + [f.name], f.body[doc:], False)
        return (sets, FunctionDef(f.name, args, body, f.decorators, f.returns, f.type_params, f.is_async))

    def class_def(self, path: list[str], c: ClassDef, in_loop: bool) -> tuple[list[Stmt], ClassDef]:
        names: list[str] = []  # what its body binds, which a method's default would read there
        for s in c.body:
            match s.s:
                case Assign(ts, _):
                    for t in ts:
                        names.extend(target_names(t))
                case AnnAssign(t):
                    names.extend(target_names(t))
                case FunctionDef(name):
                    names.append(name)
                case _:
                    pass
        fields = not in_loop and any(is_dataclass_mark(d) for d in c.decorators)
        before: list[Stmt] = []
        checks: list[Stmt] = []
        body: list[Stmt] = []
        for s in c.body:
            match s.s:
                case FunctionDef() as f:
                    sets, g = self.func(path + [c.name], names, f, in_loop)
                    before.extend(sets)
                    body.append(Stmt(g, s.loc))
                case AnnAssign(Expr(e=Name(x)) as t, ann, d, simple) if fields and held_apart(ann, d):
                    # (a dataclass's field with such a default, one value for every object: a factory gives it)
                    if d is None:
                        continue
                    self.needs_field = True
                    m = At(d.loc)
                    var = default_var(path, c.name, x)
                    # (of the field's type, so that every object gets one value, made once)
                    before.append(m.assign(var, d) if c.type_params else Stmt(AnnAssign(m.name(var), ann, d, True), d.loc))
                    # (dataclasses looks at it when the decorator runs)
                    mark = At(next(k.loc for k in c.decorators if is_dataclass_mark(k)))
                    checks.append(mark.s(ExprStmt(mark.call(mark.name(FIELD_VALUE), [mark.text(x), mark.name(var)]))))
                    factory = m.e(Lambda(Arguments([], [], None, [], [], None, []), m.name(var)))
                    made_by = m.e(Call(m.name("field"), [], [Keyword("default_factory", factory, d.loc)]))
                    body.append(Stmt(AnnAssign(t, ann, made_by, simple), s.loc))
                case _:
                    body.append(s)
        return (before + checks, ClassDef(c.name, c.bases, c.keywords, body, c.decorators, c.type_params))

    def block(self, path: list[str], ss: list[Stmt], in_loop: bool) -> list[Stmt]:
        out: list[Stmt] = []
        for s in ss:
            match s.s:
                case FunctionDef() as f:
                    before, g = self.func(path, [], f, in_loop)
                    out.extend(before)
                    out.append(Stmt(g, s.loc))
                case ClassDef() as c:
                    before, k = self.class_def(path, c, in_loop)
                    out.extend(before)
                    out.append(Stmt(k, s.loc))
                case If(test, a, b):
                    out.append(Stmt(If(test, self.block(path, a, in_loop), self.block(path, b, in_loop)), s.loc))
                case For(t, it, a, b):
                    out.append(Stmt(For(t, it, self.block(path, a, True), self.block(path, b, in_loop)), s.loc))
                case While(test, a, b):
                    out.append(Stmt(While(test, self.block(path, a, True), self.block(path, b, in_loop)), s.loc))
                case With(items, a):
                    out.append(Stmt(With(items, self.block(path, a, in_loop)), s.loc))
                case Try(a, hs, b, last):
                    handlers = [Handler(h.type, h.name, self.block(path, h.body, in_loop), h.loc) for h in hs]
                    body = self.block(path, a, in_loop)
                    rest = self.block(path, b, in_loop)
                    out.append(Stmt(Try(body, handlers, rest, self.block(path, last, in_loop)), s.loc))
                case _:
                    out.append(s)
        return out
