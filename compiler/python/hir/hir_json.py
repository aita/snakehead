# SPDX-License-Identifier: MIT
"""Reads a program's HIR from its JSON (docs/design/hir-json.md, version 19): what the passes ported
need of it. The raise sets and fail flags in the document are kept apart (Found), to compare with."""

from __future__ import annotations

from dataclasses import dataclass

from base.json_value import JInt, JNull, JObj, Json, JStr, as_int, as_obj, as_text
from hir.hir import (
    Arith,
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    BoolOp,
    BoolTag,
    BoundMethod,
    Builtin,
    Call,
    Callee,
    CallValue,
    CBuiltin,
    CCtor,
    CFunc,
    CGeneric,
    CGenericMethod,
    Chain,
    Closure,
    Cls,
    CMethod,
    Comp,
    Compare,
    Const,
    ConstRef,
    CSuper,
    Desc,
    Entry,
    Enum,
    EnumTag,
    Expr,
    ExprStmt,
    Field,
    FieldRec,
    FloatLit,
    FloatTag,
    ForIter,
    ForList,
    Format,
    ForRange,
    Func,
    FuncRef,
    GenericRef,
    Handler,
    If,
    IfExp,
    Index,
    IntLit,
    IntTag,
    Items,
    Leaf,
    ListLit,
    Local,
    Meth,
    Module,
    NarrowedAs,
    Neg,
    NoneTag,
    Not,
    NotNone,
    Operator,
    Param,
    Part,
    Program,
    Raise,
    Return,
    SetField,
    SetIndex,
    Simple,
    Stmt,
    StmtDesc,
    StrLit,
    StrTag,
    Tag,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TCoro,
    TDict,
    TDictView,
    TEnum,
    Test,
    TFixed,
    TFloat,
    TFrozenSet,
    TFunc,
    TGen,
    TInt,
    TIter,
    TJob,
    TList,
    TLiteral,
    TNone,
    ToFloat,
    TOptional,
    TPlain,
    Try,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TType,
    TUnion,
    TVar,
    Ty,
    UnionCast,
    UnionGet,
    Unpack,
    Unsafe,
    ValueTag,
    Var,
    While,
    Widen,
    With,
    Yield,
    YieldFrom,
)
from syntax.own_member import IN_TEXTS, note_text


@dataclass
class Found:
    """What the OCaml pass found of a function or method: its classes' indexes, its fail flag."""

    raises: list[int]
    fails: bool


@dataclass(eq=False)
class Document:
    program: Program
    functions: list[Found]
    methods: list[Found]


def null(v: Json) -> bool:
    return isinstance(v, JNull)


def ints(o: JObj, key: str) -> list[int]:
    return [as_int(x) for x in o.items(key)]


def optional_text(o: JObj, key: str) -> str | None:
    return None if null(o.at(key)) else o.text(key)


def place(o: JObj) -> tuple[int, int]:
    loc = ints(o, "loc")
    return (loc[0], loc[1])


def hex_int(digits: str) -> int:
    return int(digits, 16)


def text_bytes(v: Json) -> bytes:
    """A str of the program's, in UTF-8; one that is none is written as {"hex": ...}."""
    match v:
        case JStr(s):
            return s.encode("utf-8")
        case _:
            return bytes.fromhex(as_obj(v).text("hex"))


def use_name(use: JObj) -> str:
    match use.text("k"):
        case "passed" | "key":
            return ""
        case "raises":
            return use.text("text")
        case _:
            return use.text("name")


def leading_args(v: Json) -> int:
    """How many arguments of a constructor's call are the exception's args as well (Leading k)."""
    if null(v):
        return 0
    o = as_obj(v)
    return o.integer("count") if o.text("k") == "leading" else 0


def builtin_flag(op: JObj) -> bool:
    match op.text("k"):
        case "print":
            return op.flag("stderr")
        case "contains":
            return op.flag("negated")
        case _:
            return False


def builtin_ref(op: JObj) -> int:
    match op.text("k"):
        case "enum_of" | "enum_named" | "enum_all":
            return op.integer("enum")
        case "class_object":
            return op.integer("class")
        case _:
            return -1


EFFECTS = ["pure", "ordered", "heap"]  # (levels.PURE, ORDERED, HEAP)


class Reader:
    def __init__(self, doc: JObj) -> None:
        self.doc = doc
        self.types: list[Ty] = []
        self.classes = [Cls(i, as_obj(c).text("name"), as_obj(c).text("module")) for i, c in enumerate(doc.items("classes"))]
        self.enums: list[Enum] = []
        self.fields: list[FieldRec] = []
        self.variables: list[Var] = []
        self.functions: list[Func] = []
        self.methods = [
            Meth(i, as_obj(m).text("name"), self.classes[as_obj(m).integer("class")])
            for i, m in enumerate(doc.items("methods"))
        ]
        self.builtins: list[Builtin] = []
        self.constants: list[Const] = []
        self.make_tables()

    def make_tables(self) -> None:
        """The records, each without what may name another (program() fills that in)."""
        doc = self.doc
        for t in doc.items("types"):
            self.types.append(self.read_type(as_obj(t)))
        for x in doc.items("fields"):
            o = as_obj(x)
            self.fields.append(FieldRec(o.text("name"), self.ty(o, "type")))
        for x in doc.items("variables"):
            o = as_obj(x)
            v = Var(o.integer("id"), self.ty(o, "type"), not null(o.at("global")), o.flag("boxed"), o.flag("rebound"))
            v.name = o.text("name")
            v.cpp_name = o.text("cpp_name")
            v.module = as_text(o.at("global")) if v.is_global else ""
            v.raw = o.flag("raw")
            v.maybe_unbound = o.flag("maybe_unbound")
            v.forward_flag = optional_text(o, "forward_flag")
            self.variables.append(v)
        for i, x in enumerate(doc.items("functions")):
            o = as_obj(x)
            loc = ints(o, "loc")
            tparams = [as_obj(t).text("name") for t in o.items("type_params")]
            self.functions.append(Func(i, o.text("name"), o.text("module"), loc[0], loc[1], tparams))
        for i, x in enumerate(doc.items("enums")):
            self.enums.append(self.read_enum(i, as_obj(x)))
        for x in doc.items("builtins"):
            self.builtins.append(self.read_builtin(as_obj(x)))
        for x in doc.items("constants"):
            o = as_obj(x)
            match o.at("int"):
                case JStr(n):
                    exact: int | None = int(n)
                case _:
                    exact = None
            k = Const(
                Expr(Leaf("none"), TNone()), exact, o.text("name"), o.text("module"), self.ty(o, "type"), self.cls(o, "class")
            )
            if not null(o.at("runtime")):
                made = o.obj("runtime")
                k.runtime = made.text("cpp") if made.text("k") == "host_value" else made.text("k")
            self.constants.append(k)

    # -- types and built-ins --

    def ty(self, o: JObj, key: str) -> Ty:
        return self.types[o.integer(key)]

    def tys(self, o: JObj, key: str) -> list[Ty]:
        return [self.types[i] for i in ints(o, key)]

    def maybe(self, t: Ty) -> Ty:
        """A `T | Any`, as the `T | None` it is held as (hir.ml's or_none)."""
        match t:
            case TClass(i) if as_obj(self.doc.items("classes")[i]).flag("value"):
                return TUnion((t, TNone()), True)
            case TClass() | TIter() | TGen() | TCoro() | TJob() | TFunc() | TType() | TPlain():
                return TOptional(t, True)
            case _:
                return TUnion((t, TNone()), True)

    def read_type(self, o: JObj) -> Ty:
        match o.text("k"):
            case "int":
                return TInt()
            case "float":
                return TFloat()
            case "bool":
                return TBool()
            case "str":
                return TStr()
            case "bytes":
                return TBytes()
            case "bytearray":
                return TByteArray()
            case "array":
                return TArray(self.ty(o, "item"))
            case "none":
                return TNone()
            case "any":
                return TAny()
            case "list":
                return TList(self.ty(o, "item"))
            case "set":
                return TSet(self.ty(o, "item"))
            case "frozenset":
                return TFrozenSet(self.ty(o, "item"))
            case "optional":
                return TOptional(self.ty(o, "item"))
            case "iterator":
                return TIter(self.ty(o, "item"))
            case "tuple_of":
                return TTupleOf(self.ty(o, "item"))
            case "tuple":
                return TTuple(tuple(self.tys(o, "items")))
            case "union":
                return TUnion(tuple(self.tys(o, "members")))
            case "dict":
                return TDict(self.ty(o, "key"), self.ty(o, "value"))
            case "dict_view":
                return TDictView(o.text("view"), self.ty(o, "key"), self.ty(o, "value"))
            case "class":
                return TClass(o.integer("class"))
            case "enum":
                return TEnum(o.integer("enum"))
            case "fixed":
                return TFixed(o.text("fixed"))
            case "function":
                return TFunc(tuple(self.tys(o, "params")), self.ty(o, "result"))
            case "generator":
                return TGen(self.ty(o, "yields"), self.ty(o, "sends"), self.ty(o, "returns"))
            case "coroutine":
                return TCoro(self.ty(o, "result"))
            case "job":
                return TJob(self.ty(o, "result"))
            case "type_var":
                return TVar(o.text("name"))
            case "type":
                return TType(self.ty(o, "of"))
            case "maybe":
                return self.maybe(self.ty(o, "item"))
            case "literal":
                return TLiteral(self.ty(o, "base"), tuple([literal(as_obj(v)) for v in o.items("values")]))
            case k:
                return TPlain(k)

    def read_builtin(self, o: JObj) -> Builtin:
        op = o.obj("op")
        cpp = o.obj("cpp")
        args = o.obj("args")
        form = cpp.text("k")
        name = op.text("name") if "name" in op.values else op.text("fixed") if "fixed" in op.values else op.text("lent") if "lent" in op.values else ""
        of: Ty | None = None
        if "of" in op.values:
            match op.at("of"):
                case JInt(i):
                    of = self.types[i]
                case _:
                    pass
        note_text(name)
        return Builtin(
            op.text("k"),
            name,
            of,
            form,
            "" if form == "form" else cpp.text("name"),
            o.flag("fails"),
            o.flag("writes_receiver"),
            builtin_flag(op),
            "sep_end" in op.values and op.flag("sep_end"),
            builtin_ref(op),
            EFFECTS.index(o.text("effect")),
            args.text("k"),
            args.text("why") if args.text("k") == "stored" else "",
            optional_text(o, "allocates"),
            o.flag("waits"),
        )

    def read_enum(self, i: int, o: JObj) -> Enum:
        members: list[tuple[str, int | str]] = []
        for x in o.items("members"):
            m = as_obj(x)
            value = m.obj("value")
            exact: int | str = value.text("value")
            if value.text("k") == "int":
                exact = int(value.text("value"))
            members.append((m.text("name"), exact))
        aliases = [(as_obj(x).text("name"), as_obj(x).integer("member")) for x in o.items("aliases")]
        e = Enum(i, o.text("name"), o.text("module"), o.text("kind"), members, aliases)
        e.methods = [(as_obj(x).text("name"), self.func(as_obj(x), "function")) for x in o.items("methods")]
        e.statics = [as_text(x) for x in o.items("statics")]
        e.properties = [as_text(x) for x in o.items("properties")]
        e.own_str = self.optional_func(o, "str")
        e.own_repr = self.optional_func(o, "repr")
        e.loc = place(o)
        return e

    # -- records --

    def cls(self, o: JObj, key: str) -> Cls | None:
        v = o.at(key)
        return None if null(v) else self.classes[as_int(v)]

    def var(self, o: JObj, key: str) -> Var | None:
        v = o.at(key)
        return None if null(v) else self.variables[as_int(v)]

    def meth(self, o: JObj, key: str) -> Meth | None:
        v = o.at(key)
        return None if null(v) else self.methods[as_int(v)]

    def func(self, o: JObj, key: str) -> Func:
        return self.functions[o.integer(key)]

    def optional_func(self, o: JObj, key: str) -> Func | None:
        return None if null(o.at(key)) else self.func(o, key)

    def params(self, o: JObj) -> list[Param]:
        out: list[Param] = []
        for x in o.items("params"):
            p = as_obj(x)
            out.append(
                Param(
                    p.text("name"),
                    self.ty(p, "type"),
                    p.text("kind"),
                    self.optional_expr(p, "default"),
                    self.variables[p.integer("var")],
                    p.text("lent"),
                )
            )
        return out

    def tag(self, o: JObj) -> Tag:
        match o.text("k"):
            case "int":
                return IntTag(int(o.text("value")))
            case "float":
                return FloatTag(o.text("bits"), o.text("text"))
            case "bool":
                return BoolTag(o.flag("value"))
            case "str":
                return StrTag(o.text("value"))
            case "none":
                return NoneTag()
            case "enum":
                return EnumTag(o.integer("enum"), o.integer("member"))
            case "value":
                return ValueTag(self.classes[o.integer("class")], [self.tag(as_obj(x)) for x in o.items("fields")])
            case k:
                raise ValueError(f"unknown constant {k}")

    def fill_field(self, f: FieldRec, o: JObj) -> None:
        f.default = self.optional_expr(o, "default")
        f.factory = self.optional_expr(o, "factory")
        f.init = o.flag("init")
        f.loc = place(o)
        f.init_var = o.flag("init_var")
        f.keyword_only = o.flag("keyword_only")
        f.in_repr = o.flag("repr")
        f.in_compare = o.flag("compare")
        f.in_hash = None if null(o.at("hash")) else o.flag("hash")
        f.tags = [self.tag(as_obj(x)) for x in o.items("tags")]
        f.metadata = [Entry(as_obj(x).text("name"), self.tag(as_obj(x).obj("value"))) for x in o.items("metadata")]

    def fill_class(self, c: Cls, o: JObj) -> None:
        c.kind = o.obj("kind").text("k")
        if c.kind == "erased":
            c.erased = self.cls(o.obj("kind"), "protocol")
        if c.kind == "typed_dict":
            c.not_required = [as_text(x) for x in o.obj("kind").items("not_required")]
        c.loc = place(o)
        c.builtin = o.flag("builtin")
        c.host = not null(o.at("host"))
        if c.host:
            c.cpp = o.obj("host").text("cpp")
            c.host_module = optional_text(o.obj("host"), "module")
        c.base = self.cls(o, "base")
        c.subclasses = [self.classes[i] for i in ints(o, "subclasses")]
        c.origin = self.cls(o, "origin")
        c.targs = self.tys(o, "type_args")
        c.value = o.flag("value")
        c.fields = [self.fields[i] for i in ints(o, "fields")]
        c.methods = [self.methods[i] for i in ints(o, "methods")]
        c.dataclass = o.flag("dataclass")
        c.deq = o.flag("eq")
        c.dhash = o.flag("hash")
        c.drepr = o.flag("repr")
        c.dfields = [self.fields[i] for i in ints(o, "dataclass_fields")]
        c.dinit = self.meth(o, "dataclass_init")
        c.dstr = self.meth(o, "default_str")
        c.dfmt = self.meth(o, "default_format")
        c.maybe_unset = [as_text(x) for x in o.items("maybe_unset")]
        c.class_vars = [self.constants[i] for i in ints(o, "class_vars")]
        c.frozen = o.flag("frozen")
        c.dslots = o.flag("slots")
        c.dorder = o.flag("order")
        c.compared = o.flag("compared")
        c.ordered = o.flag("ordered")
        c.hashed = o.flag("hashed")
        c.is_self = o.flag("is_self")
        c.tparams = [as_obj(x).text("name") for x in o.items("type_params")]
        c.constrained = constrained(o)
        c.constraints = constraints(o)
        c.skips_base_init = o.flag("skips_base_init")
        c.init_skipped = o.flag("init_skipped")
        c.printed = o.flag("printed")
        c.two_phase = o.flag("two_phase")
        c.class_values = [(as_obj(x).text("name"), as_obj(x).text("variable")) for x in o.items("class_values")]
        c.object_values = [as_text(x) for x in o.items("object_values")]

    def fill_func(self, f: Func, o: JObj) -> None:
        f.params = self.params(o)
        f.result = self.ty(o, "result")
        f.generator = not null(o.at("yields"))
        if f.generator:
            f.yields = self.ty(o, "yields")
        f.constrained = constrained(o)
        f.constraints = constraints(o)
        f.noalloc = optional_place(o, "noalloc")
        f.noraise = optional_place(o, "noraise")
        f.decorated = len(o.items("decorators")) > 0
        f.is_async = o.flag("async")
        f.exceptions_pass = o.flag("exceptions_pass")
        f.traceback_name = optional_text(o, "traceback_name")
        f.cpp_name = optional_text(o, "cpp_name")
        f.captures = [self.variables[i] for i in ints(o, "captures")]
        f.captures_self = self.cls(o, "captures_self")
        f.instances = [(self.tys(as_obj(x), "type_args"), self.func(as_obj(x), "function")) for x in o.items("instances")]
        f.host = not null(o.at("host"))
        if f.host:
            host = o.obj("host")
            f.cpp = host.text("cpp")
            f.must_be_statement = host.flag("reenters")
            f.allocates = host.flag("allocates")
            # (a call of a C function, through its wrapper, may run what C calls)
            f.reenters = host.flag("reenters") or (host.text("cpp").startswith("ffi_fn_") and self.c_calls())
        f.body = self.block(o, "body")

    def fill_meth(self, m: Meth, o: JObj) -> None:
        m.loc = place(o)
        m.params = self.params(o)
        m.result = self.ty(o, "result")
        m.is_async = o.flag("async")
        m.is_virtual = o.flag("virtual")
        m.tparams = [as_obj(x).text("name") for x in o.items("type_params")]
        m.constrained = constrained(o)
        m.constraints = constraints(o)
        m.noalloc_at = optional_place(o, "noalloc")
        m.noraise_at = optional_place(o, "noraise")
        m.allocation = allocation(o)
        m.user_property = any(is_name(as_obj(x), "property") for x in o.items("decorators"))
        m.decorated = len(o.items("decorators")) > 0
        script = null(o.at("host"))
        m.static = script and any(is_name(as_obj(x), "staticmethod") for x in o.items("decorators"))
        m.class_level = m.static or (script and any(is_name(as_obj(x), "classmethod") for x in o.items("decorators")))
        m.traceback_name = optional_text(o, "traceback_name")
        m.instances = [
            (self.tys(as_obj(x), "type_args"), self.methods[as_obj(x).integer("method")]) for x in o.items("instances")
        ]
        m.host = not null(o.at("host"))
        m.noraise = not null(o.at("noraise"))
        m.overrides = [self.methods[i] for i in ints(o, "overridden_by")]
        m.body = self.block(o, "body")
        if m.host:
            host = o.obj("host")
            m.cpp = host.text("cpp")
            m.is_property = host.flag("property")
            m.allocates = host.flag("allocates")
            m.setter = self.meth(host, "setter")
            # (a stub's, which the pass takes as given)
            m.raises = [self.classes[i] for i in ints(o, "raises")]

    # -- expressions --

    def expr(self, o: JObj, key: str) -> Expr:
        return self.read_expr(o.obj(key))

    def exprs(self, o: JObj, key: str) -> list[Expr]:
        return [self.read_expr(as_obj(x)) for x in o.items(key)]

    def read_expr(self, o: JObj) -> Expr:
        loc = o.items("loc")
        return Expr(self.desc(o.text("k"), o), self.ty(o, "type"), as_int(loc[0]), as_int(loc[1]))

    def desc(self, k: str, o: JObj) -> Desc:
        match k:
            case "int" | "big_int":
                return IntLit(int(o.text("value")))
            case "float":
                bits = hex_int(o.text("bits"))
                return FloatLit(bits == 0 or bits == 1 << 63, bits)
            case "str":
                data = text_bytes(o.at("value"))
                return StrLit(len(data), data, False)
            case "bytes":
                data = bytes.fromhex(o.text("hex"))
                return StrLit(len(data), data, True)
            case "bool":
                return Leaf(k, 1 if o.flag("value") else 0)
            case "enum_member":
                return Leaf(k, o.integer("enum"), o.integer("member"))
            case "type_ref":
                return Leaf(k, 0, 0, self.ty(o, "of"))
            case "none" | "self":
                return Leaf(k)
            case "local":
                return Local(self.variables[o.integer("var")])
            case "const":
                return ConstRef(self.constants[o.integer("const")])
            case "field":
                return Field(self.expr(o, "object"), self.fields[o.integer("field")], self.classes[o.integer("class")])
            case "call":
                return Call(self.callee(o.obj("callee")), self.exprs(o, "args"), ints(o, "order"))
            case "arith":
                return Arith(o.text("op"), self.expr(o, "left"), self.expr(o, "right"))
            case "neg":
                return Neg(self.expr(o, "value"))
            case "not":
                return Not(self.expr(o, "value"))
            case "compare":
                return Compare(o.text("op"), self.expr(o, "left"), self.expr(o, "right"))
            case "chain":
                return Chain(self.exprs(o, "operands"), [as_text(x) for x in o.items("ops")])
            case "and" | "or":
                return BoolOp(self.exprs(o, "operands"), k == "and")
            case "if_exp":
                return IfExp(self.expr(o, "test"), self.expr(o, "then"), self.expr(o, "else"))
            case "index":
                return Index(self.expr(o, "object"), self.expr(o, "index"))
            case "list":
                return ListLit(self.exprs(o, "items"))
            case "tuple":
                return Items(self.exprs(o, "items"), False, [])
            case "pack":
                return Items(
                    [self.expr(as_obj(x), "value") for x in o.items("items")],
                    True,
                    [as_obj(x).flag("spread") for x in o.items("items")],
                )
            case "format":
                parts = [self.part(as_obj(p)) for p in o.items("parts")]
                return Format([p.value for p in parts if p.value is not None], parts)
            case "to_float":
                return ToFloat(self.expr(o, "value"))
            case "widen":
                return Widen(self.expr(o, "value"))
            case "union_cast":
                return UnionCast(self.expr(o, "value"))
            case "union_get":
                return UnionGet(self.expr(o, "value"), o.integer("member"))
            case "to_union" | "is_instance":
                return Test(k, self.expr(o, "value"), o.integer("member"))
            case "instance_of":
                return Test(k, self.expr(o, "value"), 0, self.classes[o.integer("class")])
            case "is_none":
                return Test(k, self.expr(o, "value"), 0, None, None, o.flag("is"))
            case "widen_union" | "type_of" | "truth":
                return Test(k, self.expr(o, "value"))
            case "has_field":
                return Test(k, self.expr(o, "object"), 0, None, self.fields[o.integer("field")], o.flag("optional"))
            case "narrowed_as":
                use = o.obj("use")
                return NarrowedAs(
                    self.expr(o, "value"),
                    self.classes[o.integer("class")],
                    optional_text(o, "attribute"),
                    use.text("k"),
                    use_name(use),
                )
            case "not_none":
                use = o.obj("use")
                return NotNone(self.expr(o, "value"), use.text("k"), use_name(use))
            case "closure":
                return Closure(self.func(o, "function"))
            case "func_ref":
                return FuncRef(self.func(o, "function"))
            case "generic_ref":
                return GenericRef(self.func(o, "function"), self.tys(o, "type_args"))
            case "bound_method":
                return BoundMethod(self.expr(o, "object"), self.methods[o.integer("method")])
            case "call_value":
                return CallValue(self.expr(o, "function"), self.exprs(o, "args"), ints(o, "order"))
            case "operator":
                return Operator(self.methods[o.integer("method")], self.expr(o, "left"), self.expr(o, "right"))
            case "comp":
                return Comp(self.block(o, "body"), self.variables[o.integer("result")])
            case _:
                raise ValueError(f"unknown expression {k}")

    def callee(self, o: JObj) -> Callee:
        match o.text("k"):
            case "function":
                return CFunc(self.func(o, "function"))
            case "generic":
                return CGeneric(self.func(o, "function"), self.tys(o, "type_args"))
            case "method":
                return CMethod(self.methods[o.integer("method")])
            case "generic_method":
                return CGenericMethod(self.methods[o.integer("method")], self.tys(o, "type_args"))
            case "super":
                return CSuper(self.methods[o.integer("method")])
            case "constructor":
                return CCtor(self.classes[o.integer("class")], leading_args(o.at("exception_args")), o.integer("site"))
            case "builtin":
                return CBuiltin(self.builtins[o.integer("builtin")])
            case k:
                raise ValueError(f"unknown callee {k}")

    def part(self, o: JObj) -> Part:
        match o.text("k"):
            case "text":
                return Part(text_bytes(o.at("value")), None, -1)
            case "fixed":
                return Part(b"", self.expr(o, "value"), o.integer("digits"))
            case _:
                return Part(b"", self.expr(o, "value"), -1)

    # -- statements --

    def block(self, o: JObj, key: str) -> list[Stmt]:
        return [self.read_stmt(as_obj(s)) for s in o.items(key)]

    def read_stmt(self, o: JObj) -> Stmt:
        loc = o.items("loc")
        return Stmt(self.stmt(o), o.integer("id"), as_int(loc[0]), as_int(loc[1]))

    def target(self, o: JObj) -> Var:
        return self.variables[o.integer("target")]

    def optional_expr(self, o: JObj, key: str) -> Expr | None:
        return None if null(o.at(key)) else self.expr(o, key)

    def stmt(self, o: JObj) -> StmtDesc:
        match o.text("k"):
            case "assign":
                return Assign(self.target(o), self.expr(o, "value"))
            case "set_field":
                return SetField(
                    self.expr(o, "object"),
                    self.expr(o, "value"),
                    self.classes[o.integer("class")],
                    self.fields[o.integer("field")],
                )
            case "set_index":
                return SetIndex(self.expr(o, "object"), self.expr(o, "index"), self.expr(o, "value"))
            case "aug_local":
                return AugLocal(self.target(o), o.text("op"), self.expr(o, "value"))
            case "aug_field":
                return AugField(
                    self.expr(o, "object"),
                    self.fields[o.integer("field")],
                    o.text("op"),
                    self.expr(o, "value"),
                    self.classes[o.integer("class")],
                )
            case "aug_index":
                return AugIndex(self.expr(o, "object"), self.expr(o, "index"), o.text("op"), self.expr(o, "value"))
            case "unpack":
                return Unpack([self.variables[i] for i in ints(o, "targets")], self.expr(o, "value"))
            case "expr":
                return ExprStmt(self.expr(o, "value"))
            case "if":
                return If(self.expr(o, "test"), self.block(o, "then"), self.block(o, "else"))
            case "while":
                return While(self.expr(o, "test"), self.block(o, "body"))
            case "for_range":
                step = int(o.text("step"))
                return ForRange(self.target(o), self.expr(o, "start"), self.expr(o, "stop"), step, self.block(o, "body"))
            case "for_list":
                return ForList(self.target(o), self.expr(o, "iterable"), self.block(o, "body"))
            case "for_iter":
                return ForIter(self.target(o), self.expr(o, "iterable"), self.block(o, "body"))
            case "return":
                return Return(self.optional_expr(o, "value"))
            case "raise":
                return Raise(self.optional_expr(o, "exception"), self.var(o, "caught"))
            case "try":
                handlers = [self.handler(as_obj(h)) for h in o.items("handlers")]
                return Try(self.block(o, "body"), handlers, self.block(o, "else"), self.block(o, "finally"))
            case "with":
                enter = self.methods[o.integer("enter")]
                leave = self.methods[o.integer("exit")]
                return With(self.expr(o, "manager"), self.var(o, "target"), enter, leave, self.block(o, "body"))
            case "yield":
                return Yield(self.expr(o, "value"), self.var(o, "target"))
            case "yield_from":
                return YieldFrom(self.expr(o, "value"), self.var(o, "target"))
            case "await":
                return Await(self.expr(o, "value"), self.var(o, "target"))
            case "base_init":
                return BaseInit(self.methods[o.integer("method")], self.exprs(o, "args"), ints(o, "order"))
            case "break" | "continue" | "pass" | "super_init" as k:
                return Simple(k)
            case k:
                raise ValueError(f"unknown statement {k}")

    def handler(self, o: JObj) -> Handler:
        classes = [self.classes[i] for i in ints(o, "classes")]
        loc = ints(o, "loc")
        return Handler(classes, self.var(o, "var"), self.block(o, "body"), self.var(o, "unbind"), loc[0], loc[1])

    # -- the program --

    def module(self, o: JObj) -> Module:
        funcs: list[Func] = []
        classes: list[Cls] = []
        items: list[Func | Cls | Const] = []
        enums: list[Enum] = []
        for item in o.items("items"):
            x = as_obj(item)
            match x.text("k"):
                case "function":
                    funcs.append(self.func(x, "function"))
                    items.append(funcs[-1])
                case "class":
                    classes.append(self.classes[x.integer("class")])
                    items.append(classes[-1])
                case "const":
                    items.append(self.constants[x.integer("const")])
                case "enum":
                    enums.append(self.enums[x.integer("enum")])
                case _:
                    pass
        path = o.at("path")
        init = o.at("init")
        return Module(
            o.text("name"),
            "" if null(path) else as_text(path),
            o.text("file"),
            "" if null(o.at("python_name")) else o.text("python_name"),
            o.text("mode"),
            o.flag("dynamic"),
            o.text("source"),
            None if null(o.at("main")) else self.func(o, "main"),
            funcs,
            classes,
            None if null(init) else self.functions[as_int(init)],
            [self.func(as_obj(x), "function") for x in o.items("closures")],
            [self.func(as_obj(x), "outer") for x in o.items("closures")],
            [self.func(as_obj(x), "function") for x in o.items("method_closures")],
            [self.classes[as_obj(x).integer("class")] for x in o.items("method_closures")],
            items,
            enums,
            [as_text(x) for x in o.items("private_names")],
        )

    def c_calls(self) -> bool:
        """Whether C may call the program: a module of snakehead.ffi declares an extern "Python"."""
        return not null(self.doc.at("called_by_c"))

    def program(self) -> Program:
        doc = self.doc
        if doc.text("format") != "snakehead-hir" or doc.integer("version") != 19:
            raise ValueError("not a version 19 snakehead-hir document")
        for c, o in zip(self.classes, doc.items("classes")):
            self.fill_class(c, as_obj(o))
        for v, o in zip(self.variables, doc.items("variables")):
            v.flag = self.var(as_obj(o), "flag")
        for d, o in zip(self.fields, doc.items("fields")):
            self.fill_field(d, as_obj(o))
        for k, o in zip(self.constants, doc.items("constants")):
            k.value = self.expr(as_obj(o), "value")
        for f, o in zip(self.functions, doc.items("functions")):
            self.fill_func(f, as_obj(o))
        for m, o in zip(self.methods, doc.items("methods")):
            self.fill_meth(m, as_obj(o))
        modules = [self.module(as_obj(m)) for m in doc.items("modules")]
        declared = [self.classes[i] for i in ints(doc, "declared_classes")]
        protocols = {as_obj(x).text("name"): self.classes[as_obj(x).integer("class")] for x in doc.items("protocol_params")}
        called = [self.functions[i] for i in ints(doc, "called_by_c")] if self.c_calls() else []
        given = [self.classes[i] for i in ints(doc, "type_arguments")]
        return Program(
            doc.text("name"),
            modules,
            self.classes,
            declared,
            protocols,
            self.functions,
            self.methods,
            called,
            doc.flag("ffi"),
            given,
            self.enums,
            doc.integer("root"),
            doc.flag("reflects"),
            32 if doc.text("int") == "wrap32" else 64,
            doc.text("int") == "big",
        )


def constrained(o: JObj) -> list[bool]:
    """Which type parameters of a definition have constraints: a bound written as a tuple."""
    out: list[bool] = []
    for x in o.items("type_params"):
        p = as_obj(x)
        out.append(not null(p.at("bound")) and p.obj("bound").text("k") == "tuple")
    return out


def constraints(o: JObj) -> dict[str, list[str]]:
    """The names a constrained type parameter's bound is written with; "" for what is no name."""
    out: dict[str, list[str]] = {}
    for x, has in zip(o.items("type_params"), constrained(o)):
        if has:
            p = as_obj(x)
            parts = [as_obj(c) for c in p.obj("bound").items("items")]
            out[p.text("name")] = [c.text("name") if c.text("k") == "name" else "" for c in parts]
    return out


def optional_place(o: JObj, key: str) -> tuple[int, int] | None:
    if null(o.at(key)):
        return None
    loc = ints(o, key)
    return (loc[0], loc[1])


def allocation(o: JObj) -> Unsafe | None:
    if null(o.at("allocation")):
        return None
    u = o.obj("allocation")
    at = ints(u, "at")
    root = ints(u, "root_at")
    return Unsafe((at[0], at[1]), [as_text(x) for x in u.items("path")], (root[0], root[1]), u.text("root"))


def is_name(o: JObj, name: str) -> bool:
    """Whether an expression as written (a decorator) is that name."""
    return o.text("k") == "name" and o.text("name") == name


def literal(o: JObj) -> str:
    """One value of a Literal, as text: its kind and its value."""
    kind = o.text("k")
    match kind:
        case "enum":
            return f"enum {o.integer('member')}"
        case "bool":
            return f"bool {o.flag('value')}"
        case _:
            return f"{kind} {o.text('value')}"


def found(rows: list[Json]) -> list[Found]:
    return [Found(ints(as_obj(o), "raises"), as_obj(o).flag("fails")) for o in rows]


def read_document(doc: JObj, any_int: bool = False) -> Document:
    """The program; `any_int`: also one whose int has a fixed size, which the passes do not know."""
    if not any_int and doc.text("int") != "big":
        raise ValueError("a program whose int has a fixed size: this port folds ints of any size only")
    IN_TEXTS.clear()
    return Document(Reader(doc).program(), found(doc.items("functions")), found(doc.items("methods")))
