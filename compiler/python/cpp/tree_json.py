# SPDX-License-Identifier: MIT
"""Reads what `snakehead emit cpp -X dump-cpp-tree` writes (compiler/ocaml/src/driver/tree_dump.ml): a program's
C++ trees and what is needed beside them to write its files.

The subset has no json module and no recursive type for its values, so Reader takes the values one
after another in the order the dump has them, straight into the classes of cpp.py: no tree of JSON
values is made in between. The dump has no spaces between its tokens."""

from __future__ import annotations

from dataclasses import dataclass

from base.chars import BACKSLASH, COMMA, MINUS, NINE, QUOTE, ZERO
from cpp.cpp import (
    Arrow,
    Bin,
    Blank,
    Block,
    Brace,
    Braced,
    Break,
    Call,
    Case,
    Check,
    Comment,
    Cond,
    Continue,
    DBlank,
    DComment,
    Decl,
    DeclS,
    DFunc,
    DNamespace,
    Dot,
    DStruct,
    DText,
    Eq,
    ExceptClause,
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
    MBlank,
    Member,
    MemberInit,
    MField,
    MFunc,
    MText,
    NoInit,
    Post,
    Return,
    Rows,
    Stmt,
    StmtDesc,
    Switch,
    TCheck,
    Test,
    TestS,
    TPass,
    TRaise,
    TMissed,
    TRequire,
    TryGuard,
    TSafepoint,
    Un,
    While,
    WithGuard,
)
from cpp.emit import FunctionDigest


class Reader:
    def __init__(self, text: str) -> None:
        self.data = text.encode("utf-8")
        self.pos = 0

    def fail(self, what: str) -> ValueError:
        return ValueError(f"the C++ tree at byte {self.pos}: {what} expected")

    def next(self) -> int:
        """The first byte of the next value, the comma before it passed."""
        c = self.data[self.pos]
        if c == COMMA:
            self.pos += 1
            c = self.data[self.pos]
        return c

    def expect(self, c: str) -> None:
        if self.next() != ord(c):
            raise self.fail(c)
        self.pos += 1

    def accept(self, c: str) -> bool:
        """Whether the next byte is c, which is then passed."""
        if self.data[self.pos] != ord(c):
            return False
        self.pos += 1
        return True

    def null(self) -> bool:
        """Whether the next value is null, which is then passed."""
        if self.next() != 0x6E:
            return False
        self.pos += 4
        return True

    def boolean(self) -> bool:
        value = self.next() == 0x74
        self.pos += 4 if value else 5
        return value

    def integer(self) -> int:
        negative = self.next() == MINUS
        if negative:
            self.pos += 1
        n = 0
        c = self.data[self.pos]
        while ZERO <= c <= NINE:
            n = n * 10 + (c - ZERO)
            self.pos += 1
            c = self.data[self.pos]
        return -n if negative else n

    def string(self) -> str:
        if self.next() != QUOTE:
            raise self.fail("a string")
        start = self.pos + 1
        end = self.data.find(b'"', start)
        text = self.data[start:end]
        if b"\\" in text:
            return self.escaped(start)
        self.pos = end + 1
        return text.decode("utf-8")

    def escaped(self, start: int) -> str:
        """A string with escapes, from start."""
        parts: list[str] = []
        i = start
        c = self.data[i]
        while c != QUOTE:
            if c == BACKSLASH:
                parts.append(self.data[start:i].decode("utf-8"))
                e = chr(self.data[i + 1])
                i += 2
                if e == "n":
                    parts.append("\n")
                elif e == "t":
                    parts.append("\t")
                elif e == "r":
                    parts.append("\r")
                elif e == "b":
                    parts.append("\b")
                elif e == "f":
                    parts.append("\f")
                elif e == "u":
                    # (a control character: the dump writes any other as it is)
                    parts.append(chr(int(self.data[i : i + 4].decode("ascii"), 16)))
                    i += 4
                else:
                    parts.append(e)
                start = i
            else:
                i += 1
            c = self.data[i]
        parts.append(self.data[start:i].decode("utf-8"))
        self.pos = i + 1
        return "".join(parts)

    def optional_string(self) -> str | None:
        return None if self.null() else self.string()

    def optional_integer(self) -> int | None:
        return None if self.null() else self.integer()

    def strings(self) -> list[str]:
        out: list[str] = []
        self.expect("[")
        while not self.accept("]"):
            out.append(self.string())
        return out

    def key(self, name: str) -> None:
        if self.string() != name:
            raise self.fail(name)
        self.expect(":")


# -- the tree ---------------------------------------------------------------------------------


def read_expr(r: Reader) -> Expr:
    r.expect("[")
    e = expr_node(r, r.string())
    r.expect("]")
    return e


def expr_node(r: Reader, tag: str) -> Expr:
    if tag == "Id":
        return Id(r.string())
    if tag == "Line":
        return Line(r.integer())
    if tag == "Call":
        return Call(read_expr(r), read_exprs(r))
    if tag == "Bin":
        return Bin(r.string(), read_expr(r), read_expr(r))
    if tag == "Un":
        return Un(r.string(), read_expr(r))
    if tag == "Dot":
        return Dot(read_expr(r), r.string())
    if tag == "Arrow":
        return Arrow(read_expr(r), r.string())
    if tag == "Index":
        return Index(read_expr(r), read_expr(r))
    if tag == "Cond":
        return Cond(read_expr(r), read_expr(r), read_expr(r))
    if tag == "Braced":
        return Braced(r.optional_string(), read_exprs(r))
    if tag == "Rows":
        return Rows(r.string(), r.string(), read_exprs(r))
    if tag == "Post":
        return Post(r.string(), read_expr(r))
    if tag == "Lined":
        return Lined(r.integer(), read_expr(r))
    raise r.fail("an expression")


def read_exprs(r: Reader) -> list[Expr]:
    out: list[Expr] = []
    r.expect("[")
    while not r.accept("]"):
        out.append(read_expr(r))
    return out


def read_init(r: Reader) -> Init:
    r.expect("[")
    init = init_node(r, r.string())
    r.expect("]")
    return init


def init_node(r: Reader, tag: str) -> Init:
    if tag == "NoInit":
        return NoInit()
    if tag == "Eq":
        return Eq(read_expr(r))
    if tag == "Brace":
        return Brace(read_exprs(r))
    raise r.fail("an initialiser")


def read_test(r: Reader) -> Test:
    r.expect("[")
    test = test_node(r, r.string())
    r.expect("]")
    return test


def test_node(r: Reader, tag: str) -> Test:
    if tag == "TCheck":
        return TCheck(r.integer())
    if tag == "TRequire":
        return TRequire(read_expr(r), r.integer())
    if tag == "TMissed":
        return TMissed(read_expr(r), r.string())
    if tag == "TPass":
        return TPass()
    if tag == "TSafepoint":
        return TSafepoint(r.integer())
    if tag == "TRaise":
        return TRaise(read_expr(r), r.integer())
    raise r.fail("a test")


def read_stmt(r: Reader) -> Stmt:
    r.expect("[")
    r.expect("[")
    st = stmt_node(r, r.string())
    r.expect("]")
    x = Stmt(st, r.optional_integer())
    r.expect("]")
    return x


def read_stmts(r: Reader) -> list[Stmt]:
    out: list[Stmt] = []
    r.expect("[")
    while not r.accept("]"):
        out.append(read_stmt(r))
    return out


def stmt_node(r: Reader, tag: str) -> StmtDesc:
    if tag == "Comment":
        return Comment(r.strings())
    if tag == "Decl":
        return DeclS(r.string(), r.string(), read_init(r))
    if tag == "ExprS":
        return ExprS(read_expr(r))
    if tag == "Return":
        return Return(None if r.null() else read_expr(r))
    if tag == "If":
        return If(read_expr(r), read_stmts(r), read_stmts(r))
    if tag == "Check":
        return Check(read_expr(r), read_stmt(r))
    if tag == "Test":
        return TestS(read_test(r))
    if tag == "While":
        return While(read_expr(r), read_stmts(r))
    if tag == "For":
        r.expect("[")
        type_name = r.optional_string()
        var = r.string()
        start = read_expr(r)
        cond = read_expr(r)
        step = read_expr(r)
        r.expect("]")
        return For(type_name, var, start, cond, step, read_stmts(r))
    if tag == "ForEach":
        return ForEach(r.string(), r.string(), read_expr(r), read_stmts(r))
    if tag == "Block":
        return Block(read_stmts(r))
    if tag == "Break":
        return Break()
    if tag == "Continue":
        return Continue()
    if tag == "Switch":
        return Switch(read_expr(r), read_stmts(r))
    if tag == "Case":
        return Case(r.string())
    if tag == "TryGuard":
        body = read_stmts(r)
        excepts: list[ExceptClause] = []
        r.expect("[")
        while not r.accept("]"):
            r.expect("[")
            excepts.append(ExceptClause(r.strings(), r.optional_string(), read_stmts(r)))
            r.expect("]")
        otherwise = None if r.null() else read_stmts(r)
        return TryGuard(body, excepts, otherwise, None if r.null() else read_stmts(r))
    if tag == "WithGuard":
        return WithGuard(read_expr(r), r.string(), r.optional_string(), read_stmts(r), read_stmts(r), r.integer())
    if tag == "Blank":
        return Blank()
    raise r.fail("a statement")


def read_func(r: Reader) -> Func:
    r.expect("[")
    comment = r.strings()
    ret = r.string()
    name = r.string()
    params = r.strings()
    qual = r.string()
    inits: list[MemberInit] = []
    r.expect("[")
    while not r.accept("]"):
        r.expect("[")
        inits.append(MemberInit(r.string(), read_expr(r)))
        r.expect("]")
    f = Func(comment, ret, name, params, qual, inits, read_stmts(r), r.optional_integer(), r.string(), r.strings())
    r.expect("]")
    return f


def read_member(r: Reader) -> Member:
    r.expect("[")
    m = member_node(r, r.string())
    r.expect("]")
    return m


def member_node(r: Reader, tag: str) -> Member:
    if tag == "MField":
        return MField(r.string(), r.string(), read_init(r))
    if tag == "MText":
        return MText(r.string())
    if tag == "MFunc":
        return MFunc(read_func(r))
    if tag == "MBlank":
        return MBlank()
    raise r.fail("a member")


def read_decl(r: Reader) -> Decl:
    r.expect("[")
    d = decl_node(r, r.string())
    r.expect("]")
    return d


def read_decls(r: Reader) -> list[Decl]:
    out: list[Decl] = []
    r.expect("[")
    while not r.accept("]"):
        out.append(read_decl(r))
    return out


def decl_node(r: Reader, tag: str) -> Decl:
    if tag == "DComment":
        return DComment(r.strings())
    if tag == "DText":
        return DText(r.string())
    if tag == "DStruct":
        comment = r.strings()
        name = r.string()
        base = r.optional_string()
        members: list[Member] = []
        r.expect("[")
        while not r.accept("]"):
            members.append(read_member(r))
        return DStruct(comment, name, base, members, r.optional_integer())
    if tag == "DFunc":
        return DFunc(read_func(r))
    if tag == "DNamespace":
        return DNamespace(r.string(), r.boolean(), read_decls(r))
    if tag == "DBlank":
        return DBlank()
    raise r.fail("a declaration")


def read_file(r: Reader) -> File:
    r.expect("[")
    f = File(r.strings(), r.boolean(), r.strings(), r.strings(), r.optional_string(), r.strings(), read_decls(r), [])
    r.expect("]")
    return f


# -- the program around it --------------------------------------------------------------------


@dataclass
class Module:
    name: str
    namespace: str
    file: str
    guard: int | None  # the line of the main guard's call
    imports: list[str]  # the program's modules it imports
    closure: list[str]  # the headers of its import closure
    lines: list[str]  # the Python source's lines, stripped
    locs: dict[int, int]  # the Python line of each statement's id
    tree: File
    main: File | None  # the entry point's file
    digests: list[FunctionDigest]  # what the OCaml printer's function_digests gives


@dataclass
class Cycle:
    unit: str
    members: list[str]
    closure: list[str]


@dataclass
class Program:
    name: str
    root: str
    modules: bool
    split_members: bool
    order: list[str]  # the units, each after the ones it imports
    cycles: list[Cycle]
    generated: set[int]  # the ids of the methods the compiler generated
    mods: list[Module]


def read_module(r: Reader) -> Module:
    r.expect("{")
    r.key("name")
    name = r.string()
    r.key("namespace")
    namespace = r.string()
    r.key("file")
    file = r.string()
    r.key("guard")
    guard = r.optional_integer()
    r.key("imports")
    imports = r.strings()
    r.key("closure")
    closure = r.strings()
    r.key("lines")
    lines = r.strings()
    r.key("locs")
    locs: dict[int, int] = {}
    r.expect("[")
    while not r.accept("]"):
        r.expect("[")
        id = r.integer()
        locs[id] = r.integer()
        r.expect("]")
    r.key("tree")
    tree = read_file(r)
    r.key("main")
    main = None if r.null() else read_file(r)
    r.key("digests")
    digests: list[FunctionDigest] = []
    r.expect("[")
    while not r.accept("]"):
        r.expect("[")
        digests.append(FunctionDigest(r.string(), r.string()))
        r.expect("]")
    r.expect("}")
    return Module(name, namespace, file, guard, imports, closure, lines, locs, tree, main, digests)


def read_program(text: str) -> Program:
    r = Reader(text)
    r.expect("{")
    r.key("program")
    name = r.string()
    r.key("root")
    root = r.string()
    r.key("modules")
    modules = r.boolean()
    r.key("split_members")
    split_members = r.boolean()
    r.key("order")
    order = r.strings()
    r.key("cycles")
    cycles: list[Cycle] = []
    r.expect("[")
    while not r.accept("]"):
        r.expect("{")
        r.key("unit")
        unit = r.string()
        r.key("members")
        members = r.strings()
        r.key("closure")
        cycles.append(Cycle(unit, members, r.strings()))
        r.expect("}")
    r.key("generated")
    generated: set[int] = set()
    r.expect("[")
    while not r.accept("]"):
        generated.add(r.integer())
    r.key("mods")
    mods: list[Module] = []
    r.expect("[")
    while not r.accept("]"):
        mods.append(read_module(r))
    r.expect("}")
    return Program(name, root, modules, split_members, order, cycles, generated, mods)
