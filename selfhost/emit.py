# SPDX-License-Identifier: MIT
"""The emitter (compiler/lib/cpp/emit.ml): prints the C++ tree with its own formatting (4-space
indents, functions with the brace on its own line, statements K&R style) and records which C++
line each statement starts on, for the source map.

Lengths are of the UTF-8 text, as OCaml's strings are bytes: where a line breaks and how far its
rest is indented depend on them. What looks at one character after another reads bytes (chars.py)."""

from __future__ import annotations

from dataclasses import dataclass, replace
from typing import Final, TypeAlias

from chars import (
    APOSTROPHE,
    BACKSLASH,
    CLOSE_PAREN,
    COMMA,
    OPEN_BRACE,
    OPEN_PAREN,
    QUOTE,
    SPACE,
    closes,
    is_ident,
    opens,
)
from cpp import (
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
    MField,
    MFunc,
    MText,
    NoInit,
    Post,
    Return,
    Rows,
    Stmt,
    Switch,
    TCheck,
    TestS,
    TPass,
    TRaise,
    TRequire,
    TryGuard,
    TSafepoint,
    Un,
    While,
    WithGuard,
)
from md5 import md5_hex


def byte_len(s: str) -> int:
    return len(s) if s.isascii() else len(s.encode("utf-8"))


# -- expressions ------------------------------------------------------------------------------

BIN_PREC: Final[dict[str, int]] = {
    "*": 12,
    "/": 12,
    "%": 12,
    "+": 11,
    "-": 11,
    "<<": 10,
    ">>": 10,
    "<": 9,
    "<=": 9,
    ">": 9,
    ">=": 9,
    "==": 8,
    "!=": 8,
    # the bit operators (a constant (1 | 4) ^ x lost its parentheses)
    "&": 7,
    "^": 6,
    "|": 5,
    "&&": 4,
    "||": 3,
    "=": 2,
    "+=": 2,
    "-=": 2,
    "*=": 2,
    "/=": 2,
}


def bin_prec(op: str) -> int:
    return BIN_PREC.get(op, 1)


# A Lined operand's mark in the text of a line: the line breaks there (Out.put_line).
MARK_START: Final = "\x01"
MARK_END: Final = "\x02"

# The line breaks of a table of rows in the text of a line (Rows, Out.plain_line): the next line
# one level further in, one level out, at the same level.
BREAK_IN: Final = "\x03"
BREAK_OUT: Final = "\x04"
BREAK_SAME: Final = "\x05"

# Whether the Python source lines the generated code carries for error messages print as
# themselves (a build) or as 0 (the function digests, which must not change when a line moves
# above a function).
src_lines = True


def source_line(line: int) -> int:
    return line if src_lines else 0


def prec(e: Expr) -> int:
    match e:
        case Lined(_, operand):
            return prec(operand)
        case Id(text):
            return 14 if text.startswith("-") else 16
        case Line():
            return 16
        case Call() | Dot() | Arrow() | Index() | Braced() | Rows() | Post():
            return 15
        case Un():
            return 14
        case Bin(op, _, _):
            return bin_prec(op)
        case Cond():
            return 2


def clarify(op: str, x: Expr) -> bool:
    """Parentheses C++ does not need but -Wparentheses and MSVC's C4554 ask for, which also keep
    the C++ reading as the Python does: & inside ^ or |, ^ inside |, + or - inside a shift."""
    match x:
        case Lined(_, operand):
            return clarify(op, operand)
        case Bin(inner, _, _):
            if op == "^":
                return inner == "&"
            if op == "|":
                return inner == "&" or inner == "^"
            if op == "<<" or op == ">>":
                return inner == "+" or inner == "-"
            return False
        case _:
            return False


def paren_if(needs: bool, text: str) -> str:
    return "(" + text + ")" if needs else text


def exprs(xs: list[Expr]) -> str:
    return ", ".join([expr(x) for x in xs])


def arg(e: Expr) -> str:
    """A call's argument: one on a continuation line through snakehead::line_arg (core.hpp), which
    keeps its line under GCC."""
    match e:
        case Lined(id, operand):
            return f"{MARK_START}{id}{MARK_END}snakehead::line_arg({expr(operand)})"
        case _:
            return expr(e)


def expr(e: Expr) -> str:
    match e:
        case Id(text):
            return text
        case Line(line):
            return str(source_line(line))
        case Call(func, args):
            return postfix(func) + "(" + ", ".join([arg(a) for a in args]) + ")"
        case Dot(base, member):
            return postfix(base) + "." + member
        case Arrow(base, member):
            return postfix(base) + "->" + member
        case Index(base, index):
            return postfix(base) + "[" + expr(index) + "]"
        case Braced(type_name, items):
            return (type_name if type_name is not None else "") + "{" + exprs(items) + "}"
        case Rows(make, row, rows):
            table = f",{BREAK_SAME}".join([expr(x) for x in rows])
            return (
                f"[] {{{BREAK_IN}static constexpr {row} snk_rows_[] = {{{BREAK_IN}{table},{BREAK_OUT}}};"
                f"{BREAK_SAME}return {make}(snk_rows_);{BREAK_OUT}}}()"
            )
        case Post(op, operand):
            return postfix(operand) + op
        case Lined(id, operand):
            return f"{MARK_START}{id}{MARK_END}{expr(operand)}"
        case Un(op, operand):
            inner = expr(operand)
            return op + paren_if(prec(operand) < 14 or (inner != "" and inner[0] == op[0]), inner)
        case Bin(op, a, b):
            p = bin_prec(op)
            right_assoc = p == 2
            pa = prec(a)
            pb = prec(b)
            left = paren_if(pa < p or (right_assoc and pa <= p) or clarify(op, a), expr(a))
            right = paren_if(pb < p or (not right_assoc and pb <= p) or clarify(op, b), expr(b))
            return left + " " + op + " " + right
        case Cond(c, a, b):
            last = expr(b) if isinstance(b, Cond) else cond_part(b)
            return cond_part(c) + " ? " + cond_part(a) + " : " + last


def cond_part(e: Expr) -> str:
    return paren_if(prec(e) <= 2, expr(e))


def postfix(e: Expr) -> str:
    return paren_if(prec(e) < 15, expr(e))


# -- breaking long lines ----------------------------------------------------------------------

# A line longer than 100 columns is broken after the commas of its first argument list (a call's
# or a brace initialiser's), the continuation lines aligned after the opening bracket, as many
# arguments to a line as fit.
WIDTH: Final = 100

BREAK_OPS: Final[list[bytes]] = [b" / ", b" * ", b" + ", b" - ", b" && ", b" || "]


def wrap_binary(indent: int, text: bytes) -> list[bytes]:
    """Without an argument list to break: after the last operator outside brackets that fits, the
    rest aligned under the start of the expression."""
    n = len(text)
    depth = 0
    quote = False
    best = -1
    best_len = 0
    expr_start = 0
    i = 0
    while i < n:
        c = text[i]
        if quote:
            if c == BACKSLASH:
                i += 1
            elif c == QUOTE:
                quote = False
        else:
            if c == QUOTE:
                quote = True
            elif opens(c):
                depth += 1
            elif closes(c):
                depth -= 1
            if depth == 0:
                if expr_start == 0 and text.startswith(b" = ", i):
                    expr_start = i + 3
                if expr_start == 0 and i == 0 and n > 7 and text.startswith(b"return "):
                    expr_start = 7
                if c == SPACE and i > expr_start:
                    for op in BREAK_OPS:
                        if text.startswith(op, i) and indent + i + len(op) - 1 <= WIDTH:
                            best = i
                            best_len = len(op)
        i += 1
    if best < 0:
        return [text]
    rest = b" " * expr_start + text[best + best_len :]
    if len(rest) >= n:
        return [text]
    return [text[: best + best_len - 1]] + wrap_binary(indent, rest)


def next_open(text: bytes, start: int) -> int:
    """The next opening bracket from start outside a string or character literal (one inside a
    literal is not a place to break the line); -1 when there is none."""
    n = len(text)
    i = start
    quote = False
    while i < n:
        c = text[i]
        if quote:
            if c == BACKSLASH:
                i += 1
            elif c == QUOTE:
                quote = False
        elif c == QUOTE:
            quote = True
        elif c == APOSTROPHE and i + 2 < n and text[i + 1] != BACKSLASH and text[i + 2] == APOSTROPHE:
            i += 2
        elif c == APOSTROPHE and i + 3 < n and text[i + 1] == BACKSLASH and text[i + 3] == APOSTROPHE:
            i += 3
        elif c == OPEN_PAREN or c == OPEN_BRACE:
            return i
        i += 1
    return -1


@dataclass
class ArgList:
    """The bracket that opens an argument list, the commas at its top level, the closing one."""

    open: int
    commas: list[int]
    close: int


def find_args(text: bytes) -> ArgList | None:
    """The first bracket whose contents have commas at their top level."""
    n = len(text)
    o = next_open(text, 0)
    while o >= 0:
        depth = 0
        commas: list[int] = []
        close = -1
        quote = False
        i = o + 1
        while close < 0 and i < n:
            c = text[i]
            if quote:
                if c == BACKSLASH:
                    i += 1
                elif c == QUOTE:
                    quote = False
            elif c == QUOTE:
                quote = True
            elif opens(c):
                depth += 1
            elif closes(c):
                if depth == 0:
                    close = i
                else:
                    depth -= 1
            elif c == COMMA and depth == 0:
                commas.append(i)
            i += 1
        if commas and close > 0:
            return ArgList(o, commas, close)
        o = next_open(text, o + 1)
    return None


def break_args(indent: int, text: bytes, args: ArgList) -> list[bytes]:
    pieces: list[bytes] = []
    start = args.open + 1
    for comma in args.commas:
        pieces.append(text[start : comma + 1])
        start = comma + 2
    # the last piece with what follows the list
    pieces.append(text[start:])
    pad = b" " * (args.open + 1)
    lines: list[bytes] = []
    cur = text[: args.open + 1] + pieces[0]
    for p in pieces[1:]:
        if indent + len(cur) + 1 + len(p) <= WIDTH:
            cur = cur + b" " + p
        else:
            lines.append(cur)
            cur = pad + p
    lines.append(cur)
    return lines


def wrap(indent: int, text: str) -> list[str]:
    if indent + byte_len(text) <= WIDTH or text.startswith("//"):
        return [text]
    data = text.encode("utf-8")
    args = find_args(data)
    lines = wrap_binary(indent, data) if args is None else break_args(indent, data, args)
    return [line.decode("utf-8") for line in lines]


# -- output with line numbers -----------------------------------------------------------------


@dataclass
class StmtRecord:
    """A C++ line and the HIR id of the statement that starts on it."""

    line: int
    id: int


@dataclass
class FuncRecord:
    """The frame of a function of the program (one with a fn_, which a traceback names), from its
    opening brace to its closing one, with its Python name and def line; machine: a generator's
    machine function, part of the generator's frame."""

    line: int
    last: int
    def_line: int
    name: str
    machine: bool


@dataclass
class LambdaRecord:
    """A guard's lambda (a try's body or clause, a with's body), which is part of the function
    around it."""

    line: int
    last: int


Record: TypeAlias = StmtRecord | FuncRecord | LambdaRecord


def record_line(r: Record) -> int:
    match r:
        case StmtRecord(line, _) | FuncRecord(line, _, _, _, _) | LambdaRecord(line, _):
            return line


def comment_line(text: str) -> str:
    """A comment line. A backslash at its end would splice the next line of C++ into the comment,
    so such a line gets a closing mark."""
    # a Lined operand's marks never come from a comment's text (a Python line quoted in it may
    # hold the bytes, in a string literal): written as escapes there
    text = text.replace(MARK_START, "\\x01").replace(MARK_END, "\\x02")
    text = text.replace(BREAK_IN, "\\x03").replace(BREAK_OUT, "\\x04").replace(BREAK_SAME, "\\x05")
    if text == "":
        return "//"
    if text.endswith("\\"):
        return "// " + text + " (end of line)"
    return "// " + text


class Out:
    """The text printed so far, the number of the line that comes next, and the records."""

    def __init__(self) -> None:
        self.buf: list[str] = []
        self.line = 1
        self.records: list[Record] = []

    def text(self) -> str:
        return "".join(self.buf)

    def record(self, src: int | None) -> None:
        if src is not None:
            self.records.append(StmtRecord(self.line, src))

    def plain_line(self, indent: int, text: str) -> None:
        """A line with the breaks of a table's rows in it (Rows): each piece a line of its own."""
        if BREAK_IN not in text:
            self.wrapped_line(indent, text)
            return
        start = 0
        for i, c in enumerate(text):
            if c == BREAK_IN or c == BREAK_OUT or c == BREAK_SAME:
                self.wrapped_line(indent, text[start:i])
                start = i + 1
                if c == BREAK_IN:
                    indent += 1
                elif c == BREAK_OUT:
                    indent -= 1
        self.wrapped_line(indent, text[start:])

    def wrapped_line(self, indent: int, text: str) -> None:
        if text == "":
            self.buf.append("\n")
            self.line += 1
            return
        pad = "    " * indent
        for t in wrap(indent * 4, text):
            self.buf.append(pad)
            self.buf.append(t)
            self.buf.append("\n")
            # a text may hold line breaks of its own (a template head before its declaration):
            # each one is a line of the file, which the records count
            self.line += 1 + t.count("\n")

    def put_line(self, indent: int, text: str) -> None:
        """A line, broken before each Lined operand's mark: the operand starts a C++ line of its
        own, two levels in, recorded for its Python line, so that an error in it is reported there
        (a compiler gives an operation the line where it starts)."""
        if MARK_START not in text:
            self.plain_line(indent, text)
            return
        pieces = text.split(MARK_START)
        first = pieces[0].rstrip(" ")
        if first != "":
            self.plain_line(indent, first)
        for p in pieces[1:]:
            k = p.index(MARK_END)
            self.record(int(p[:k]))
            self.plain_line(indent + 2, p[k + 1 :].rstrip(" "))

    def comment(self, indent: int, lines: list[str]) -> None:
        for text in lines:
            self.put_line(indent, comment_line(text))


@dataclass
class FnConstant:
    """A function body's fn_: the name in it (a C++ string literal's text), its def line, and
    whether it is a generator's machine function (its fn_ is [[maybe_unused]])."""

    name: str
    def_line: int
    machine: bool


def is_int(text: str) -> bool:
    digits = text.removeprefix("-")
    return digits.isascii() and digits.isdigit()


def fn_constant(body: list[Stmt]) -> FnConstant | None:
    for x in body:
        match x.st:
            case DeclS(type_name, "fn_", Brace([Id(name), _, where])) if byte_len(name) >= 2:
                machine = type_name.startswith("[[maybe_unused]]")
                match where:
                    case Line(line):
                        return FnConstant(name[1:-1], line, machine)
                    case Id(text) if is_int(text):
                        return FnConstant(name[1:-1], int(text), machine)
                    case _:
                        pass
            case _:
                pass
    return None


def init_text(init: Init) -> str:
    match init:
        case NoInit():
            return ""
        case Eq(value):
            return " = " + expr(value)
        case Brace(items):
            return "{" + exprs(items) + "}"


def macro_arg(text: str) -> str:
    """An argument of a test macro: in parentheses where a comma outside parentheses (a template's
    arguments, `make<Pair<A, B>>()`, a braced list's items) would split it into two of the preprocessor's, or one in a table's rows,
    whose braces are none to it."""
    if BREAK_IN in text:
        return "(" + text + ")"
    data = text.encode("utf-8")
    depth = 0
    i = 0
    quote = False
    while i < len(data):
        c = data[i]
        if quote:
            if c == BACKSLASH:
                i += 1
            elif c == QUOTE:
                quote = False
        elif c == QUOTE:
            quote = True
        elif c == OPEN_PAREN:
            depth += 1
        elif c == CLOSE_PAREN:
            depth -= 1
        elif c == COMMA and depth == 0:
            return "(" + text + ")"
        i += 1
    return text


# -- statements -------------------------------------------------------------------------------


def with_at(line: int) -> str:
    """The frame and line a with_ gives its runtime for an entry (snk_fn_: this frame's, null in a
    library frame); none at line 0."""
    at = source_line(line)
    return f"snk_fn_, {at}, " if at > 0 else ""


@dataclass
class Clause:
    """A clause of a guard: the line that opens its lambda, its body, what closes it."""

    head: str
    body: list[Stmt]
    tail: str


def except_clause(classes: list[str], name: str | None, quiet: bool, body: list[Stmt]) -> Clause:
    if not classes:
        raise ValueError("Emit: an except clause of no class")
    kind = "except" if len(classes) == 1 else "except_as"
    var = " " + name if name is not None else ""
    head = f"snakehead::{kind}<{', '.join(classes)}>([&]({classes[0]}*{var}) {{"
    if quiet:
        return Clause("snakehead::quiet(" + head, body, "}))")
    return Clause(head, body, "})")


def stmt(o: Out, ind: int, x: Stmt) -> None:
    st = x.st
    if not isinstance(st, (Comment, Blank)):
        o.record(x.src)
    match st:
        case Comment(lines):
            o.comment(ind, lines)
        case Blank():
            o.put_line(0, "")
        case DeclS(type_name, name, init):
            text = init_text(init)
            if name == "fn_" and not src_lines:
                # a function's fn_ is {name, file, line}: its line is a source position like a Line's
                match init:
                    case Brace(items) if len(items) >= 3:
                        items = items.copy()
                        items[2] = Id("0")
                        text = init_text(Brace(items))
                    case _:
                        pass
            o.put_line(ind, type_name + " " + name + text + ";")
        case ExprS(value):
            o.put_line(ind, expr(value) + ";")
        case Return(None):
            o.put_line(ind, "return;")
        case Return(result):
            if result is not None:
                o.put_line(ind, "return " + expr(result) + ";")
        case Break():
            o.put_line(ind, "break;")
        case Continue():
            o.put_line(ind, "continue;")
        case Check(cond, then):
            o.put_line(ind, "if (" + expr(cond) + ")")
            stmt(o, ind + 1, then)
        case TestS(TCheck(line)):
            o.put_line(ind, f"SNK_CHECK({source_line(line)});")
        case TestS(TRequire(ok, line)):
            o.put_line(ind, f"SNK_REQUIRE({macro_arg(expr(ok))}, {source_line(line)});")
        case TestS(TPass()):
            o.put_line(ind, "SNK_PASS")
        case TestS(TSafepoint(line)):
            o.put_line(ind, f"SNK_SAFEPOINT({source_line(line)});")
        case TestS(TRaise(value, line)):
            o.put_line(ind, f"SNK_RAISE({macro_arg(expr(value))}, {source_line(line)});")
        case If(cond, body, otherwise):
            o.put_line(ind, "if (" + expr(cond) + ") {")
            block(o, ind + 1, body)
            else_part(o, ind, otherwise)
        case While(cond, body):
            o.put_line(ind, "while (" + expr(cond) + ") {")
            block(o, ind + 1, body)
            o.put_line(ind, "}")
        case For(var_type, var, start, cond, step, body):
            # no variable: no initialisation (`for (; i < e; ++i)`, a strip-mined loop's inner loop)
            first = ""
            if var != "":
                first = (var_type + " " if var_type is not None else "") + var + " = " + expr(start)
            o.put_line(ind, "for (" + first + "; " + expr(cond) + "; " + expr(step) + ") {")
            block(o, ind + 1, body)
            o.put_line(ind, "}")
        case ForEach(type_name, name, value, body):
            o.put_line(ind, "for (" + type_name + " " + name + " : " + expr(value) + ") {")
            block(o, ind + 1, body)
            o.put_line(ind, "}")
        case Block(body):
            o.put_line(ind, "{")
            block(o, ind + 1, body)
            o.put_line(ind, "}")
        case Switch(value, body):
            o.put_line(ind, "switch (" + expr(value) + ") {")
            block(o, ind + 1, body)
            o.put_line(ind, "}")
        case Case(label):
            o.put_line(max(0, ind - 1), label)
        case TryGuard():
            try_guard(o, ind, st)
        case WithGuard():
            with_guard(o, ind, st)


def try_guard(o: Out, ind: int, g: TryGuard) -> None:
    o.put_line(ind, "snakehead::try_(")
    clauses = [except_clause(c.classes, c.name, c.quiet, c.body) for c in g.excepts]
    if g.otherwise is not None:
        clauses.append(Clause("snakehead::otherwise([&] {", g.otherwise, "})"))
    if g.finally_ is not None:
        clauses.append(Clause("snakehead::finally([&] {", g.finally_, "})"))
    first = o.line
    o.put_line(ind + 1, "[&] {")
    block(o, ind + 2, g.body)
    o.records.append(LambdaRecord(first, o.line))
    o.put_line(ind + 1, "}," if clauses else "});")
    for i, c in enumerate(clauses):
        first = o.line
        o.put_line(ind + 1, c.head)
        block(o, ind + 2, c.body)
        o.records.append(LambdaRecord(first, o.line))
        o.put_line(ind + 1, c.tail + (");" if i == len(clauses) - 1 else ","))


def with_guard(o: Out, ind: int, g: WithGuard) -> None:
    param = g.type_name + (" " + g.name if g.name is not None else "")
    call = f"snakehead::with_({with_at(g.line)}{expr(g.manager)}, [&]({param}) {{"
    first = o.line
    o.put_line(ind, "if (" + call if g.suppressed else call)
    block(o, ind + 1, g.body)
    o.records.append(LambdaRecord(first, o.line))
    if g.suppressed:
        o.put_line(ind, "})) {")
        block(o, ind + 1, g.suppressed)
        o.put_line(ind, "}")
    else:
        o.put_line(ind, "});")


def else_part(o: Out, ind: int, otherwise: list[Stmt]) -> None:
    if not otherwise:
        o.put_line(ind, "}")
        return
    if len(otherwise) == 1:
        x = otherwise[0]
        match x.st:
            case If(cond, body, rest):
                o.record(x.src)
                o.put_line(ind, "} else if (" + expr(cond) + ") {")
                block(o, ind + 1, body)
                else_part(o, ind, rest)
                return
            case _:
                pass
    o.put_line(ind, "} else {")
    block(o, ind + 1, otherwise)
    o.put_line(ind, "}")


def block(o: Out, ind: int, body: list[Stmt]) -> None:
    for x in body:
        stmt(o, ind, x)


# -- declarations -----------------------------------------------------------------------------


def signature(f: Func) -> str:
    return (f.ret + " " if f.ret != "" else "") + f.name + "(" + ", ".join(f.params) + ")" + f.qual


def func(o: Out, ind: int, inline: bool, f: Func) -> None:
    o.comment(ind, f.comment)
    o.record(f.src)
    sig = f.prefix + signature(f)
    if not f.inits and not f.body and f.ret == "":
        o.put_line(ind, sig + " {}")
        return
    if inline and not f.inits and len(f.body) == 1:
        x = f.body[0]
        match x.st:
            case Return(value) if value is not None:
                text = "return " + expr(value) + ";"
                if byte_len(sig) + byte_len(text) + ind * 4 + 6 <= WIDTH:
                    o.record(x.src)
                    o.put_line(ind, sig + " { " + text + " }")
                    return
            case _:
                pass
    inits = [m.name + "(" + expr(m.value) + ")" for m in f.inits]
    one = sig + (" : " + ", ".join(inits) if inits else "")
    if not f.body and byte_len(one) + ind * 4 + 3 <= WIDTH:
        o.put_line(ind, one + " {}")
        return
    if inits and byte_len(one) + ind * 4 > WIDTH:
        o.put_line(ind, sig)
        for i, t in enumerate(inits):
            o.put_line(ind + 1, (": " if i == 0 else "  ") + t + ("" if i == len(inits) - 1 else ","))
    else:
        o.put_line(ind, one)
    first = o.line
    o.put_line(ind, "{")
    block(o, ind + 1, f.body)
    c = fn_constant(f.body)
    if c is not None:
        o.records.append(FuncRecord(first, o.line, c.def_line, c.name, c.machine))
    o.put_line(ind, "}")


def decl(o: Out, ind: int, d: Decl) -> None:
    match d:
        case DComment(lines):
            o.comment(ind, lines)
        case DText(text):
            o.put_line(ind, text)
        case DBlank():
            o.put_line(0, "")
        case DFunc(f):
            func(o, ind, False, f)
        case DStruct():
            struct(o, ind, d)
        case DNamespace(name, exported, decls):
            o.put_line(ind, ("export " if exported else "") + "namespace " + name + " {")
            o.put_line(0, "")
            for inner in decls:
                decl(o, ind, inner)
            o.put_line(0, "")
            o.put_line(ind, "}  // namespace " + name)


def struct(o: Out, ind: int, d: DStruct) -> None:
    o.comment(ind, d.comment)
    o.record(d.src)
    # a template: "template <class T> Name", its head on a line of its own
    name = d.name
    if name.startswith("template <"):
        k = name.index(">")
        o.put_line(ind, name[: k + 1])
        name = name[k + 1 :].strip()
    o.put_line(ind, "struct " + name + (" : " + d.base if d.base is not None else "") + " {")
    for m in d.members:
        match m:
            case MField(type_name, field_name, init):
                o.put_line(ind + 1, type_name + " " + field_name + init_text(init) + ";")
            case MText(text):
                o.put_line(ind + 1, text)
            case MBlank():
                o.put_line(0, "")
            case MFunc(f):
                func(o, ind + 1, True, f)
    o.put_line(ind, "};")


def decl_text(d: Decl) -> str:
    """The C++ text of a declaration alone (cycle_unit reads what a declaration names)."""
    o = Out()
    decl(o, 0, d)
    return o.text()


@dataclass
class Printed:
    """A file's text and its records."""

    text: str
    records: list[Record]


def includes(o: Out, f: File, blank_between: bool) -> None:
    for i in f.includes:
        o.put_line(0, "#include <" + i + ">")
    if blank_between and f.includes and f.local_includes:
        o.put_line(0, "")
    for i in f.local_includes:
        o.put_line(0, '#include "' + i + '"')


def print_file(f: File, implementation: bool = False) -> Printed:
    """implementation: the file is a module implementation unit (`module m;`, split_module), not
    the module's interface unit (`export module m;`)."""
    o = Out()
    o.comment(0, f.header)
    module_name = f.module_name
    if module_name is not None:
        if f.includes or f.local_includes:
            # the global module fragment: headers stay outside the module
            o.put_line(0, "module;")
            o.put_line(0, "")
            includes(o, f, False)
            o.put_line(0, "")
        o.put_line(0, ("module " if implementation else "export module ") + module_name + ";")
        o.put_line(0, "")
    else:
        # an ordinary header or source (the header form)
        if f.pragma_once:
            o.put_line(0, "#pragma once")
            o.put_line(0, "")
        includes(o, f, True)
    for i in f.imports:
        o.put_line(0, "import " + i + ";")
    for d in f.decls:
        o.put_line(0, "")
        decl(o, 0, d)
    return Printed(o.text(), o.records)


# -- function digests -------------------------------------------------------------------------


def canonical_hidden(text: bytes) -> bytes:
    """The locals the compiler made for the function (`snk_h_comp_39_15`), by their first
    appearance in its text, so that the name no longer holds the Python line. The scanner skips
    string literals (a program string may contain such a name), so a changed literal still changes
    the digest."""
    parts: list[bytes] = []
    names: dict[bytes, bytes] = {}
    n = len(text)
    start = 0  # what is not yet in parts
    i = 0
    quote = False
    while i < n:
        c = text[i]
        if quote:
            if c == BACKSLASH:
                i += 1
            elif c == QUOTE:
                quote = False
        elif c == QUOTE:
            quote = True
        elif c == 0x73 and text.startswith(b"snk_h_", i) and not (i > 0 and is_ident(text[i - 1])):
            j = i + 1
            while j < n and is_ident(text[j]):
                j += 1
            parts.append(text[start:i])
            parts.append(names.setdefault(text[i:j], f"snk_h_{len(names)}".encode("utf-8")))
            start = j
            i = j - 1
        i += 1
    parts.append(text[start:])
    return b"".join(parts)


@dataclass
class FunctionDigest:
    name: str
    digest: str


def digest(f: Func) -> str:
    global src_lines
    o = Out()
    saved = src_lines
    src_lines = False
    try:
        func(o, 0, False, replace(f, comment=[]))
    finally:
        src_lines = saved
    code = [line for line in o.text().split("\n") if not line.strip().startswith("//")]
    return md5_hex(canonical_hidden("\n".join(code).encode("utf-8")))


def bare_template(s: str) -> str:
    """A class template's member defined outside its class names the class `Tagged<T>`; the member
    defined inside it names it `Tagged`. The digest's key uses the bare name, so that the two
    spellings are one function."""
    lt = s.find("<")
    if lt >= 0 and lt < s.find(":"):
        gt = s.find(">", lt)
        if gt >= 0:
            return s[:lt] + s[gt + 1 :]
    return s


def add_digests(scope: str, d: Decl, out: list[FunctionDigest]) -> None:
    match d:
        case DFunc(f):
            out.append(FunctionDigest(scope + bare_template(f.name), digest(f)))
        case DStruct(_, name, _, members, _):
            if name.startswith("template <"):
                name = name[name.index(">") + 1 :].strip()
            cls = scope + name.split(" ")[0] + "::"
            for m in members:
                match m:
                    case MFunc(f):
                        out.append(FunctionDigest(cls + f.name, digest(f)))
                    case _:
                        pass
        case DNamespace(name, _, decls):
            for inner in decls:
                add_digests(scope + name + "::", inner, out)
        case _:
            pass


def function_digests(f: File) -> list[FunctionDigest]:
    """Each function of f (namespace-scope functions and member functions, by their qualified C++
    name, in the file's order) with a digest of its C++ text, its comment lines dropped.

    Independent of where the function is: the Python source lines the code carries are printed as
    0 (src_lines), and the locals the compiler made are named by their first appearance in the
    function (canonical_hidden), not by their line."""
    out: list[FunctionDigest] = []
    for d in f.decls:
        add_digests("", d, out)
    return out
