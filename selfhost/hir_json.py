# SPDX-License-Identifier: MIT
"""Reads a program's HIR from its JSON (docs/design/hir-json.md, version 8): what the effects pass
needs of it. The raise sets and fail flags in the document are kept apart (Found), to compare with."""

from __future__ import annotations

from dataclasses import dataclass

from hir import (
    Arith,
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    BoolOp,
    BoundMethod,
    Builtin,
    Call,
    CallValue,
    Callee,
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
    Expr,
    ExprStmt,
    Field,
    FieldRec,
    FloatLit,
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
    Items,
    Leaf,
    ListLit,
    Local,
    Meth,
    Module,
    NarrowedAs,
    Neg,
    Not,
    NotNone,
    Operator,
    Program,
    Raise,
    Return,
    SetField,
    SetIndex,
    Simple,
    Stmt,
    StmtDesc,
    StrLit,
    TAny,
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
    Var,
    While,
    Widen,
    With,
    Yield,
    YieldFrom,
    converts_int,
)
from json_value import JInt, JList, JNull, JObj, Json, JStr, as_int, as_list, as_obj, as_text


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


class Reader:
    def __init__(self, doc: JObj) -> None:
        self.doc = doc
        self.types: list[Ty] = []
        self.classes = [Cls(i, as_obj(c).text("name"), as_obj(c).text("module")) for i, c in enumerate(doc.items("classes"))]
        self.fields: list[FieldRec] = []
        self.variables: list[Var] = []
        self.functions: list[Func] = []
        self.methods = [Meth(i, as_obj(m).text("name"), self.classes[as_obj(m).integer("class")]) for i, m in enumerate(doc.items("methods"))]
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
            self.variables.append(Var(o.integer("id"), self.ty(o, "type"), not null(o.at("global")), o.flag("boxed"), o.flag("rebound"), o.flag("raw")))
        for i, x in enumerate(doc.items("functions")):
            o = as_obj(x)
            loc = ints(o, "loc")
            tparams = [as_obj(t).text("name") for t in o.items("type_params")]
            self.functions.append(Func(i, o.text("name"), o.text("module"), loc[0], loc[1], tparams))
        for x in doc.items("builtins"):
            self.builtins.append(self.read_builtin(as_obj(x)))
        for x in doc.items("constants"):
            o = as_obj(x)
            match o.at("int"):
                case JStr(n):
                    exact: int | None = int(n)
                case _:
                    exact = None
            self.constants.append(Const(Expr(Leaf("none"), TNone()), exact))

    # -- types and built-ins --

    def ty(self, o: JObj, key: str) -> Ty:
        return self.types[o.integer(key)]

    def tys(self, o: JObj, key: str) -> list[Ty]:
        return [self.types[i] for i in ints(o, key)]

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
            case "literal":
                return TLiteral(self.ty(o, "base"), tuple([literal(as_obj(v)) for v in o.items("values")]))
            case k:
                return TPlain(k)

    def read_builtin(self, o: JObj) -> Builtin:
        op = o.obj("op")
        cpp = o.obj("cpp")
        form = cpp.text("k")
        name = op.text("name") if "name" in op.values else ""
        of: Ty | None = None
        if "of" in op.values:
            match op.at("of"):
                case JInt(i):
                    of = self.types[i]
                case _:
                    pass
        return Builtin(
            op.text("k"), name, of, form, "" if form == "form" else cpp.text("name"), o.flag("fails"), o.flag("writes_receiver")
        )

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

    def fill_class(self, c: Cls, o: JObj) -> None:
        c.kind = o.obj("kind").text("k")
        if c.kind == "erased":
            c.erased = self.cls(o.obj("kind"), "protocol")
        c.builtin = o.flag("builtin")
        c.host = not null(o.at("host"))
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

    def fill_func(self, f: Func, o: JObj) -> None:
        f.generator = not null(o.at("yields"))
        f.host = not null(o.at("host"))
        if f.host:
            host = o.obj("host")
            # (a call of a C function, through its wrapper, may run what C calls)
            f.reenters = host.flag("reenters") or (host.text("cpp").startswith("ffi_fn_") and self.c_calls())
        f.body = self.block(o, "body")

    def fill_meth(self, m: Meth, o: JObj) -> None:
        m.ret = self.ty(o, "result")
        m.host = not null(o.at("host"))
        m.noraise = not null(o.at("noraise"))
        m.overrides = [self.methods[i] for i in ints(o, "overridden_by")]
        m.body = self.block(o, "body")
        if m.host:
            # (a stub's, which the pass takes as given)
            m.raises = [self.classes[i] for i in ints(o, "raises")]
            converted = any([converts_int(self.ty(as_obj(p), "type")) for p in o.items("params")])
            m.converts = m.noraise and not o.flag("virtual") and converted

    # -- expressions --

    def expr(self, o: JObj, key: str) -> Expr:
        return self.read_expr(o.obj(key))

    def exprs(self, o: JObj, key: str) -> list[Expr]:
        return [self.read_expr(as_obj(x)) for x in o.items(key)]

    def read_expr(self, o: JObj) -> Expr:
        return Expr(self.desc(o.text("k"), o), self.ty(o, "type"))

    def desc(self, k: str, o: JObj) -> Desc:
        match k:
            case "int" | "big_int":
                return IntLit(int(o.text("value")))
            case "float":
                bits = o.text("bits")
                return FloatLit(bits in ("0000000000000000", "8000000000000000"))
            case "str":
                match o.at("value"):
                    case JStr(s):
                        return StrLit(len(s.encode("utf-8")))
                    case v:
                        return StrLit(len(as_obj(v).text("hex")) // 2)
            case "bytes":
                return StrLit(len(o.text("hex")) // 2)
            case "bool" | "none" | "self" | "enum_member" | "type_ref":
                return Leaf(k)
            case "local":
                return Local(self.variables[o.integer("var")])
            case "const":
                return ConstRef(self.constants[o.integer("const")])
            case "field":
                return Field(self.expr(o, "object"), self.fields[o.integer("field")])
            case "call":
                return Call(self.callee(o.obj("callee")), self.exprs(o, "args"))
            case "arith":
                return Arith(o.text("op"), self.expr(o, "left"), self.expr(o, "right"), o.flag("overflows"))
            case "neg":
                return Neg(self.expr(o, "value"))
            case "not":
                return Not(self.expr(o, "value"))
            case "compare":
                return Compare(o.text("op"), self.expr(o, "left"), self.expr(o, "right"))
            case "chain":
                return Chain(self.exprs(o, "operands"), [as_text(x) for x in o.items("ops")])
            case "and" | "or":
                return BoolOp(self.exprs(o, "operands"))
            case "if_exp":
                return IfExp(self.expr(o, "test"), self.expr(o, "then"), self.expr(o, "else"))
            case "index":
                return Index(self.expr(o, "object"), self.expr(o, "index"))
            case "list":
                return ListLit(self.exprs(o, "items"))
            case "tuple":
                return Items(self.exprs(o, "items"))
            case "pack":
                return Items([self.expr(as_obj(x), "value") for x in o.items("items")])
            case "format":
                parts = [as_obj(p) for p in o.items("parts")]
                return Format([self.expr(p, "value") for p in parts if p.text("k") != "text"])
            case "to_float":
                return ToFloat(self.expr(o, "value"), o.flag("overflows"))
            case "widen":
                return Widen(self.expr(o, "value"))
            case "union_cast":
                return UnionCast(self.expr(o, "value"))
            case "union_get":
                return UnionGet(self.expr(o, "value"))
            case "to_union" | "widen_union" | "is_instance" | "instance_of" | "type_of" | "truth" | "is_none":
                return Test(k, self.expr(o, "value"))
            case "has_field":
                return Test(k, self.expr(o, "object"))
            case "narrowed_as":
                return NarrowedAs(self.expr(o, "value"))
            case "not_none":
                return NotNone(self.expr(o, "value"), o.obj("use").text("k"))
            case "closure":
                return Closure(self.func(o, "function"))
            case "func_ref":
                return FuncRef(self.func(o, "function"))
            case "generic_ref":
                return GenericRef(self.func(o, "function"))
            case "bound_method":
                return BoundMethod(self.expr(o, "object"), self.methods[o.integer("method")])
            case "call_value":
                return CallValue(self.expr(o, "function"), self.exprs(o, "args"))
            case "operator":
                return Operator(self.methods[o.integer("method")], self.expr(o, "left"), self.expr(o, "right"))
            case "comp":
                return Comp(self.block(o, "body"))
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
                return CGenericMethod(self.methods[o.integer("method")])
            case "super":
                return CSuper(self.methods[o.integer("method")])
            case "constructor":
                return CCtor(self.classes[o.integer("class")])
            case "builtin":
                return CBuiltin(self.builtins[o.integer("builtin")])
            case k:
                raise ValueError(f"unknown callee {k}")

    # -- statements --

    def block(self, o: JObj, key: str) -> list[Stmt]:
        return [Stmt(self.stmt(as_obj(s)), as_obj(s).integer("id")) for s in o.items(key)]

    def target(self, o: JObj) -> Var:
        return self.variables[o.integer("target")]

    def optional_expr(self, o: JObj, key: str) -> Expr | None:
        return None if null(o.at(key)) else self.expr(o, key)

    def stmt(self, o: JObj) -> StmtDesc:
        match o.text("k"):
            case "assign":
                return Assign(self.target(o), self.expr(o, "value"))
            case "set_field":
                return SetField(self.expr(o, "object"), self.expr(o, "value"))
            case "set_index":
                return SetIndex(self.expr(o, "object"), self.expr(o, "index"), self.expr(o, "value"))
            case "aug_local":
                return AugLocal(self.target(o), o.text("op"), self.expr(o, "value"))
            case "aug_field":
                return AugField(self.expr(o, "object"), self.fields[o.integer("field")], o.text("op"), self.expr(o, "value"))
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
                return YieldFrom(self.expr(o, "value"))
            case "await":
                return Await(self.expr(o, "value"))
            case "base_init":
                return BaseInit(self.methods[o.integer("method")], self.exprs(o, "args"))
            case "break" | "continue" | "pass" | "super_init" as k:
                return Simple(k)
            case k:
                raise ValueError(f"unknown statement {k}")

    def handler(self, o: JObj) -> Handler:
        return Handler([self.classes[i] for i in ints(o, "classes")], self.var(o, "var"), self.block(o, "body"))

    # -- the program --

    def module(self, o: JObj) -> Module:
        funcs: list[Func] = []
        classes: list[Cls] = []
        for item in o.items("items"):
            x = as_obj(item)
            match x.text("k"):
                case "function":
                    funcs.append(self.func(x, "function"))
                case "class":
                    classes.append(self.classes[x.integer("class")])
                case _:
                    pass
        path = o.at("path")
        init = o.at("init")
        return Module(
            o.text("name"),
            "" if null(path) else as_text(path),
            funcs,
            classes,
            None if null(init) else self.functions[as_int(init)],
            [self.func(as_obj(x), "function") for x in o.items("closures")],
            [self.func(as_obj(x), "function") for x in o.items("method_closures")],
        )

    def c_calls(self) -> bool:
        """Whether C may call the program: a module of snakehead.ffi declares an extern "Python"."""
        return not null(self.doc.at("called_by_c"))

    def program(self) -> Program:
        doc = self.doc
        if doc.text("format") != "snakehead-hir" or doc.integer("version") != 8:
            raise ValueError("not a version 8 snakehead-hir document")
        if doc.text("int") != "big":
            raise ValueError("a program built with --no-bigint: this port folds ints of any size only")
        for c, o in zip(self.classes, doc.items("classes")):
            self.fill_class(c, as_obj(o))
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
            doc.text("name"), modules, self.classes, declared, protocols, self.functions, self.methods, called, given
        )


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


def read_document(doc: JObj) -> Document:
    return Document(Reader(doc).program(), found(doc.items("functions")), found(doc.items("methods")))
