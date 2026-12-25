# SPDX-License-Identifier: MIT
"""A part of the checker of bodies run without the others: it is asked what the compiler's part was asked, and what it asks
the others is answered as the compiler answered it (docs/design/checker-replay.md: the file's form; compiler/ocaml/tests/crossings
writes it).

A question must be the one the compiler asked at that point: the same syntax, the same type expected, and the same state of
the body, which is then as it was after the answer. Anything else raises Differs."""

from __future__ import annotations

from dataclasses import dataclass

from base.json_value import JNull, JObj, Json, as_int, as_obj, as_text
from hir import hir
from hir.hir import Cls, Ty, Var
from hir.hir_json import Reader
from semantic.check_state import (
    BAlias,
    BClass,
    BConst,
    BEnum,
    BFunc,
    Binding,
    BModule,
    BodyState,
    BTyping,
    BVar,
    ModuleState,
    Narrowing,
    Options,
    Place,
    ProgramState,
    Report,
)
from syntax.ast_text import Reader as TreeReader
from syntax.ast_text import Writer as TreeWriter
from syntax.pyast import Call, Expr, If, Keyword, Loc, SourceError, Stmt


class Differs(Exception):
    def __init__(self, text: str) -> None:
        super().__init__(text)
        self.text = text


@dataclass(eq=False)
class Answer:
    """What the compiler gave: a value, a block, nothing, or an error."""

    value: hir.Expr | None
    block: list[hir.Stmt]
    error: SourceError | None


@dataclass(eq=False)
class Crossing:
    what: str
    loc: Loc
    text: str  # the syntax asked about
    expected: Ty | None
    cls: Cls | None
    tests: str  # what is recorded with the ifs' tests of the block
    before: int
    after: int
    gave: Answer
    asks: list["Crossing"]


def read_loc(o: JObj, key: str) -> Loc:
    v = [as_int(x) for x in o.items(key)]
    return Loc(v[0], v[1], v[2], v[3])


def texts(o: JObj, key: str) -> list[str]:
    return [as_text(x) for x in o.items(key)]


def is_null(v: Json) -> bool:
    return isinstance(v, JNull)


def place_text(p: Place) -> str:
    return ".".join([str(p.var)] + list(p.fields))


class ReplayReader:
    """The environment document, and the crossings beside it."""

    def __init__(self, doc: JObj) -> None:
        self.r = Reader(doc)
        self.state = ProgramState(self.r.program(), Options())
        self.states = [as_obj(x) for x in doc.items("states")]
        self.crossings: list[Crossing] = []
        dynamic = [m.name for m in self.state.program.modules if m.dynamic]
        for x in doc.items("environment"):
            o = as_obj(x)
            name = o.text("module")
            names = {as_obj(b).text("name"): self.binding(as_obj(b).obj("is")) for b in o.items("names")}
            enums: dict[str, dict[str, str]] = {}
            for e in o.items("enums"):
                k = as_obj(e)
                enums[k.text("name")] = {as_obj(m).text("name"): as_obj(m).text("first") for m in k.items("members")}
            self.state.modules[name] = ModuleState(name, name in dynamic, names, o.text("tree"), enums, texts(o, "no_match_args"))
        for x in doc.items("crossings"):
            self.crossings.append(self.crossing(as_obj(x)))

    def binding(self, o: JObj) -> Binding:
        match o.text("k"):
            case "class":
                return BClass(self.r.classes[o.integer("class")])
            case "function":
                return BFunc(self.r.func(o, "function"))
            case "const":
                return BConst(self.r.constants[o.integer("const")])
            case "module":
                return BModule(o.text("name"))
            case "cffi":
                return BModule(o.text("name"), True, o.flag("lib"))
            case "typing":
                return BTyping(o.text("name"))
            case "enum":
                return BEnum(self.r.enums[o.integer("enum")])
            case "alias":
                return BAlias(self.r.ty(o, "type"))
            case "variable":
                return BVar(self.r.variables[o.integer("var")])
            case k:
                raise ValueError(f"unknown binding {k}")

    def answer(self, o: JObj) -> Answer:
        nothing: list[hir.Stmt] = []
        match o.text("k"):
            case "value":
                return Answer(self.r.expr(o, "value"), nothing, None)
            case "block":
                return Answer(None, self.r.block(o, "block"), None)
            case "error":
                return Answer(None, nothing, SourceError(read_loc(o, "loc"), o.text("text")))
            case _:
                return Answer(None, nothing, None)

    def crossing(self, o: JObj) -> Crossing:
        asks = [self.crossing(as_obj(x)) for x in o.items("asks")] if "asks" in o.values else []
        tests: list[str] = []
        for x in o.items("tests"):
            t = as_obj(x)
            for y in t.items("narrows"):
                n = as_obj(y)
                tests.append(f"{t.integer('if')}:{place_text(self.place(n.obj('place')))}:{n.integer('type')}")
        return Crossing(
            o.text("what"),
            read_loc(o, "loc"),
            o.text("text"),
            None if is_null(o.at("expected")) else self.r.ty(o, "expected"),
            self.r.cls(o, "class"),
            " ".join(tests),
            o.integer("before"),
            o.integer("after"),
            self.answer(o.obj("gave")),
            asks,
        )

    # -- a body's state --

    def place(self, o: JObj) -> Place:
        return Place(o.integer("var"), tuple(texts(o, "fields")))

    def named_vars(self, o: JObj, key: str) -> list[tuple[str, Var]]:
        return [(as_obj(x).text("name"), self.r.variables[as_obj(x).integer("is")]) for x in o.items(key)]

    def numbered_vars(self, o: JObj, key: str) -> dict[int, Var]:
        return {as_obj(x).integer("stmt"): self.r.variables[as_obj(x).integer("var")] for x in o.items(key)}

    def narrowing(self, o: JObj) -> Narrowing:
        return Narrowing(
            self.place(o.obj("place")), self.r.ty(o, "type"), o.text("kind"), o.integer("count"), o.flag("assigned")
        )

    def body(self, i: int, report: Report) -> BodyState:
        return self.read_body(self.states[i], report)

    def read_body(self, o: JObj, report: Report) -> BodyState:
        b = BodyState(self.state, self.state.modules[o.text("module")], report)
        self.fill(b, o)
        return b

    def fill(self, b: BodyState, o: JObj) -> None:
        """Every part of the state as it was, but `tests`, which is what the part itself recorded."""
        b.self_cls = self.r.cls(o, "self_class")
        b.in_init = o.flag("in_init")
        b.returns = self.r.ty(o, "returns")
        b.yields = None if is_null(o.at("yields")) else self.r.ty(o, "yields")
        b.vars = {}
        for name, v in self.named_vars(o, "vars"):
            b.vars[name] = v
        b.scoped = self.named_vars(o, "scoped")
        b.local_names = {n: True for n in texts(o, "local_names")}
        b.cells = {n: True for n in texts(o, "cells")}
        b.unbound = texts(o, "unbound")
        b.params = texts(o, "params")
        b.nonlocals = texts(o, "nonlocals")
        b.captures = [self.r.variables[as_int(x)] for x in o.items("captures")]
        b.uses_self = o.flag("uses_self")
        b.outer = None if is_null(o.at("outer")) else self.read_body(o.obj("outer"), b.report)
        binding = o.obj("binding")
        b.binding = binding.text("k")
        b.binding_parameter = None
        if b.binding == "class" and not is_null(binding.at("parameter")):
            b.binding_parameter = binding.text("parameter")
        b.type_vars = texts(o, "type_vars")
        b.loops = o.integer("loops")
        b.in_finally = None if is_null(o.at("in_finally")) else o.integer("in_finally")
        b.handlers = [None if is_null(x) else self.r.variables[as_int(x)] for x in o.items("handlers")]
        b.in_comprehension = o.flag("in_comprehension")
        b.dynamic = o.flag("dynamic")
        b.in_progress = texts(o, "in_progress")
        b.narrowed = [self.narrowing(as_obj(x)) for x in o.items("narrowed")]
        b.subjects = {as_obj(x).integer("var"): self.place(as_obj(x).obj("of")) for x in o.items("subjects")}
        b.held = self.numbered_vars(o, "held")
        b.walrus = self.numbered_vars(o, "walrus")
        b.code_ran = o.integer("code_ran")
        b.loud = o.integer("loud")


# -- comparing states --


def same_vars(a: list[Var], b: list[Var]) -> bool:
    return len(a) == len(b) and all(x is y for x, y in zip(a, b))


def same_names(a: dict[str, Var], b: dict[str, Var]) -> bool:
    return len(a) == len(b) and all(n in b and b[n] is v for n, v in a.items())


def scope_difference(a: BodyState, b: BodyState) -> str:
    """The first part of the scope in which two differ, or "": what a closure may change of the function around it."""
    if not same_names(a.vars, b.vars):
        return "vars"
    if [n for n, _ in a.scoped] != [n for n, _ in b.scoped] or not same_vars(
        [v for _, v in a.scoped], [v for _, v in b.scoped]
    ):
        return "scoped"
    if sorted(a.local_names) != sorted(b.local_names) or sorted(a.cells) != sorted(b.cells):
        return "local_names"
    if a.unbound != b.unbound or a.nonlocals != b.nonlocals:
        return "names"
    if not same_vars(a.captures, b.captures) or a.uses_self != b.uses_self:
        return "captures"
    if a.outer is not None and b.outer is not None:
        inside = scope_difference(a.outer, b.outer)
        return "" if inside == "" else "outer " + inside
    return ""


def difference(a: BodyState, b: BodyState) -> str:
    """The first part of the state in which two differ, or ""."""
    scope = scope_difference(a, b)
    if scope != "":
        return scope
    if a.narrowed != b.narrowed:
        return "narrowed"
    if a.subjects != b.subjects:
        return "subjects"
    if sorted(a.held) != sorted(b.held) or sorted(a.walrus) != sorted(b.walrus):
        return "held"
    if a.loops != b.loops or a.in_comprehension != b.in_comprehension or a.dynamic != b.dynamic or a.binding != b.binding:
        return "where it is"
    if a.in_progress != b.in_progress:
        return "in_progress"
    return "" if a.code_ran == b.code_ran and a.loud == b.loud else "code_ran"


# -- the others' answers --


def add_tests(body: BodyState, types: dict[Ty, int], ss: list[Stmt], out: list[str], first: int) -> int:
    """What is recorded with the tests of a block's ifs, each by the number of the if; the next number."""
    count = first
    for s in ss:
        match s.s:
            case If(test, then, orelse):
                found = body.tests.get(id(test))
                if found is not None:
                    for place, t in found.narrows:
                        out.append(f"{count}:{place_text(place)}:{types.get(t, -1)}")
                count = add_tests(body, types, then, out, count + 1)
                count = add_tests(body, types, orelse, out, count)
            case _:
                pass
    return count


def tree(x: Expr) -> str:
    w = TreeWriter()
    w.expr(x)
    return w.text()


def block_tree(ss: list[Stmt]) -> str:
    w = TreeWriter()
    w.block(ss)
    return w.text()


class Replay:
    """The knot, for one question a part was asked."""

    def __init__(self, reader: ReplayReader, asked: Crossing) -> None:
        self.reader = reader
        self.asked = asked
        self.next = 0
        self.made = 0
        self.types: dict[Ty, int] = {}
        for i, t in enumerate(reader.r.types):
            self.types[t] = i

    def take(self, body: BodyState, what: str, text: str, expected: Ty | None, tests: str) -> Answer:
        if self.next >= len(self.asked.asks):
            raise Differs(f"asks for {what} {text}, where the compiler asks nothing more")
        c = self.asked.asks[self.next]
        self.next += 1
        if c.what != what or c.text != text:
            raise Differs(f"question {self.next}: {what} {text}, not {c.what} {c.text}")
        if c.expected != expected:
            raise Differs(f"question {self.next}: another type expected")
        if c.tests != tests:
            raise Differs(f"question {self.next}: its tests tell '{tests}', not '{c.tests}'")
        state = difference(body, self.reader.body(c.before, body.report))
        if state != "":
            raise Differs(f"question {self.next} ({what}): the state is another: {state}")
        self.reader.fill(body, self.reader.states[c.after])
        if c.gave.error is not None:
            raise c.gave.error
        return c.gave

    def value(self, a: Answer) -> hir.Expr:
        if a.value is None:
            raise Differs("the compiler gave no value")
        return a.value

    def tests_of(self, body: BodyState, ss: list[Stmt]) -> str:
        out: list[str] = []
        add_tests(body, self.types, ss, out, 0)
        return " ".join(out)

    def expr(self, body: BodyState, x: Expr, expected: Ty | None) -> hir.Expr:
        return self.value(self.take(body, "expr", tree(x), expected, ""))

    def cond(self, body: BodyState, x: Expr) -> hir.Expr:
        return self.value(self.take(body, "cond", tree(x), None, ""))

    def call(
        self, body: BodyState, loc: Loc, f: Expr, args: list[Expr], keywords: list[Keyword], expected: Ty | None
    ) -> hir.Expr:
        return self.value(self.take(body, "call", tree(Expr(Call(f, args, keywords), loc)), expected, ""))

    def block(self, body: BodyState, ss: list[Stmt]) -> list[hir.Stmt]:
        return self.take(body, "block", block_tree(ss), None, self.tests_of(body, ss)).block

    def stmt(self, body: BodyState, s: Stmt) -> list[hir.Stmt]:
        return self.take(body, "stmt", block_tree([s]), None, self.tests_of(body, [s])).block

    def fields(self, body: BodyState, c: Cls) -> None:
        # (the compiler asks only where they are not found yet)
        if self.next < len(self.asked.asks):
            q = self.asked.asks[self.next]
            if q.what == "fields" and q.cls is not None and q.cls is hir.generic_of(c):
                self.take(body, "fields", "", None, "")

    def new_stmt(self, s: hir.StmtDesc, loc: Loc) -> hir.Stmt:
        self.made -= 1
        return hir.Stmt(s, self.made, loc.line, loc.col)


def asked_stmt(c: Crossing) -> Stmt:
    return TreeReader(c.text).block()[0]
