# SPDX-License-Identifier: MIT
"""The emitter (compiler/ocaml/src/cpp/emit.ml): prints the C++ tree with its own formatting (4-space
indents, functions with the brace on its own line, statements K&R style) and records which C++
line each statement starts on, for the source map.

Lengths are of the UTF-8 text, as OCaml's strings are bytes: where a line breaks and how far its
rest is indented depend on them. What looks at one character after another reads bytes (chars.py)."""

from __future__ import annotations

from dataclasses import dataclass, replace
from typing import Final, TypeAlias

from base.chars import (
    APOSTROPHE,
    BACKSLASH,
    CLOSE_PAREN,
    COMMA,
    GREATER,
    LESS,
    MINUS,
    OPEN_BRACKET,
    OPEN_PAREN,
    QUOTE,
    SEMICOLON,
    SPACE,
    closes,
    is_ident,
    opens,
)
from base.md5 import md5_hex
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


# -- the shadow stack's roots, by name ----------------------------------------------------------

# What the lowering calls (Lower.Shadow), which the printer spells with the words of snakehead/roots.hpp.
SHADOW_NS: Final = "snakehead::shadow::"
FRAME_VAR: Final = "snk_roots_"


def slot_of(what: str, f: str) -> int | None:
    """The slot a call names: "snakehead::shadow::root<3>" is slot_of("root", f) == 3."""
    p = SHADOW_NS + what + "<"
    if f.startswith(p) and f.endswith(">"):
        n = f[len(p) : -1]
        if is_int(n):
            return int(n)
    return None


@dataclass
class RootStore:
    """A store into a slot: root<slot>(snk_roots_, value)."""

    slot: int
    value: Expr


def root_store(e: Expr) -> RootStore | None:
    match e:
        case Call(Id(f), [Id(v), value]) if v == FRAME_VAR:
            k = slot_of("root", f)
            return RootStore(k, value) if k is not None else None
        case _:
            return None


# The names of the slots of the function being printed: each its local's.
slot_names: dict[int, str] = {}


def slot_name(k: int) -> str:
    return slot_names.get(k, f"slot_{k}")


def is_name(s: str) -> bool:
    return s != "" and not "0" <= s[0] <= "9" and all(is_ident(ord(c)) for c in s)


def assigns(op: str) -> bool:
    return op.endswith("=") and op != "==" and op != "!=" and op != "<=" and op != ">="


def is_int(text: str) -> bool:
    digits = text.removeprefix("-")
    return digits.isascii() and digits.isdigit()


# -- the program's own spellings ----------------------------------------------------------------

# The marks of the lowering's that say what the types do (cpp.ml): on a None (a null pointer, or the number of the member in a
# test of a union's index()), and on the read of the value of an Optional.
MARK_NONE: Final = -9
MARK_OPTIONAL: Final = -10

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


def respell(text: str) -> str:
    """A type T | None as snakehead::Optional<T>, and how one is made, in a line of C++ or a part of one; what
    stands in a string literal or behind // is left."""
    if OPTIONAL_OPEN not in text:
        return text
    out: list[str] = []
    respell_part(text, 0, len(text), out)
    return "".join(out)


def respell_part(text: str, i: int, stop: int, out: list[str]) -> None:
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
                    respell_part(text, i + len(OPTIONAL_OPEN), comma, out)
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


def unmarked(e: Expr) -> Expr:
    while isinstance(e, Lined) and e.id < 0:
        e = e.operand
    return e


def same_place(a: Expr, b: Expr) -> bool:
    """Whether two expressions read one place, and call nothing."""
    a = unmarked(a)
    b = unmarked(b)
    if isinstance(a, Id) and isinstance(b, Id):
        return a.text == b.text and "(" not in a.text
    if isinstance(a, Dot) and isinstance(b, Dot):
        return a.member == b.member and same_place(a.base, b.base)
    if isinstance(a, Arrow) and isinstance(b, Arrow):
        return a.member == b.member and same_place(a.base, b.base)
    if isinstance(a, Un) and isinstance(b, Un):
        return a.op == "*" and b.op == "*" and same_place(a.operand, b.operand)
    return False


def optional_read(e: Expr) -> Expr | None:
    """The Optional whose value is read by an expression, if it reads one's."""
    match e:
        case Un("*", Lined(id, Call(_, [Un("&", c)]))) if id == MARK_OPTIONAL:
            return c
        case _:
            return None


NONE: Final = "snakehead::none"


def truth_of(e: Expr) -> Expr | None:
    """The Optional whose value's truth an expression is, if it is one's."""
    match e:
        case Bin("!=", Call(Id("snakehead::len"), [x]), Id("0")):
            return optional_read(x)
        case Bin("!=", x, Id("0")) | Bin("!=", x, Id("0.0")):
            return optional_read(x)
        case _:
            return optional_read(e)


def shown(e: Expr) -> Expr:
    """An expression as the program has it: x == none for a null pointer's test and for the test of a union's
    member, *x for an Optional's value, truthy(x) for its truth; by the marks, which are gone after it."""
    match e:
        case Bin(op, Call(Dot(c, "index"), []), Lined(id, _)) if id == MARK_NONE and (op == "==" or op == "!="):
            return Bin(op, c, Id(NONE))
        case Bin("&&", Bin("!=", Call(Dot(c, "index"), []), Lined(id, _)), truth) if id == MARK_NONE:
            read = truth_of(truth)
            if read is not None and same_place(read, c):
                return Call(Id("snakehead::truthy"), [c])
            return e
        case Un("*", _):
            value = optional_read(e)
            return Un("*", value) if value is not None else e
        case Un("!", a):
            match shown(a):
                case Bin("!=", c, Id(name)) if name == NONE:
                    return Bin("==", c, Id(NONE))
                case _:
                    return e
        case Lined(id, a) if id < 0:
            return Id(NONE) if id == MARK_NONE else shown(a)
        case _:
            return e


def prec(e: Expr) -> int:
    match shown(e):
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
    match shown(x):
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
        case Lined(id, operand) if id >= 0:
            return f"{MARK_START}{id}{MARK_END}snakehead::line_arg({expr(operand)})"
        case _:
            return expr(e)


def expr(e: Expr) -> str:
    e = shown(e)
    match e:
        case Id(text):
            return text
        case Line(line):
            return str(source_line(line))
        case Call(func, args):
            r = root_store(e)
            if r is not None:
                return "SNK_KEEP_AS(" + slot_name(r.slot) + ", " + expr(r.value) + ")"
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

# A line longer than 100 columns is broken, and goes on 8 columns further in than it started.
WIDTH: Final = 100
FURTHER: Final = 8


def room_at(indent: int) -> int:
    """The columns for a text indent columns in: some, however deep it stands."""
    return max(30, WIDTH - indent)


@dataclass
class Place:
    """Where a line may be broken: what it costs, the end of the line, the start of the rest."""

    cost: int
    upto: int
    start: int


def break_at(room: int, text: bytes) -> Place | None:
    """Where text may be broken so that its first line has at most room columns. The one outside the
    most brackets, the last of those; an operator's and an opening bracket's count as further in than
    a comma's, and so does one that leaves a short line. Without one that fits, the first past the
    room."""
    n = len(text)
    best: Place | None = None
    past: Place | None = None
    depth = 0
    angles = 0
    quote = False
    i = 0
    while i < n:
        c = text[i]
        # the place at this character: the end of the line, the start of the rest, its own cost
        upto = 0
        start = 0
        cost = 0
        last = False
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
        elif opens(c):
            depth += 1
            if c != OPEN_BRACKET:
                upto, start, cost = i + 1, i + 1, 2
        elif closes(c):
            depth -= 1
        elif c == LESS and i > 0 and is_ident(text[i - 1]):
            angles += 1
        elif c == GREATER and angles > 0 and text[i - 1] != MINUS:
            angles -= 1
        elif (c == COMMA or c == SEMICOLON) and i + 1 < n and text[i + 1] == SPACE:
            upto, start = i + 1, i + 2
        elif c == SPACE:
            if text.startswith(b" // ", i):
                upto, start, last = i, i + 1, True
            elif text.startswith(b" && ", i) or text.startswith(b" || ", i):
                upto, start, cost = i + 3, i + 4, 1
            elif text.startswith(b" ? ", i) or text.startswith(b" : ", i):
                upto, start, cost = i, i + 1, 1
            elif text.startswith(b" + ", i) or text.startswith(b" - ", i) or text.startswith(b" * ", i) or text.startswith(b" / ", i):
                upto, start, cost = i + 2, i + 3, 2
            elif text.startswith(b" == ", i) or text.startswith(b" != ", i) or text.startswith(b" <= ", i) or text.startswith(b" >= ", i):
                upto, start, cost = i + 3, i + 4, 2
            elif text.startswith(b" < ", i) or text.startswith(b" > ", i):
                upto, start, cost = i + 2, i + 3, 2
            elif text.startswith(b" = ", i):
                upto, start, cost = i + 2, i + 3, 3
        if upto > 0 and start < n and not text.startswith(b"[[", start):
            if upto <= room:
                cost += 4 * depth + 8 * angles + (4 if upto * 3 < room else 0)
                if best is None or cost <= best.cost:
                    best = Place(cost, upto, start)
            elif past is None:
                past = Place(0, upto, start)
        if last:
            break
        i += 1
    return best if best is not None else past


def wrap(indent: int, text: str) -> list[str]:
    if byte_len(text) <= room_at(indent) or text.startswith("//") or text.startswith("#"):
        return [text]
    lines: list[str] = []
    rest = text.encode("utf-8")
    pad = ""
    while True:
        room = room_at(indent + len(pad))
        at = None if len(rest) <= room or rest.startswith(b"//") else break_at(room, rest)
        if at is None:
            lines.append(pad + rest.decode("utf-8"))
            return lines
        lines.append(pad + rest[: at.upto].decode("utf-8"))
        rest = rest[at.start :]
        pad = " " * FURTHER


def wrap_comment(indent: int, text: str) -> list[str]:
    """A comment's line, broken at a space where it is long."""
    room = room_at(indent)
    lines: list[str] = []
    rest = text.encode("utf-8")
    while len(rest) > room:
        i = room
        while i > 12 and not (rest[i] == SPACE and rest[i - 1] != SPACE):
            i -= 1
        if i <= 12:
            break
        lines.append(rest[:i].decode("utf-8"))
        rest = b"//         " + rest[i:].strip(b" \t\r\n\x0c")
    lines.append(rest.decode("utf-8"))
    return lines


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


def attached(text: str) -> str:
    """A line of a comment that ends in a backslash, which would splice the next one, gets a mark."""
    return text + " (end of line)" if text.endswith("\\") else text


class Out:
    """The text printed so far, the number of the line that comes next, and the records. room: the
    columns of the last line that are left for words after its statement; -1: none may go there."""

    def __init__(self) -> None:
        self.buf: list[str] = []
        self.line = 1
        self.records: list[Record] = []
        self.room = -1

    def text(self) -> str:
        return "".join(self.buf)

    def record(self, src: int | None) -> None:
        if src is not None:
            self.records.append(StmtRecord(self.line, src))

    def put(self, indent: int, text: str) -> None:
        """A line of the file, indent columns in: the last of buf, without its end."""
        self.buf.append(" " * indent + text)
        self.buf.append("\n")
        self.line += 1
        self.room = WIDTH - indent - byte_len(text)

    def blank_line(self) -> None:
        self.buf.append("\n")
        self.line += 1
        self.room = -1

    def extend_line(self, text: str) -> None:
        """The last line, with text after it."""
        self.buf[-2] += text
        self.room -= byte_len(text)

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
            self.blank_line()
        elif text.startswith("//") and "\n" not in text:
            self.comment_text(indent, text)
        else:
            # (a text may hold line breaks of its own, a template head before its declaration)
            for part in text.split("\n"):
                for line in wrap(indent * 4, part):
                    self.put(indent * 4, line)

    def comment_text(self, indent: int, text: str) -> None:
        """A comment's text: "// ..."."""
        for line in wrap_comment(indent * 4, text):
            self.put(indent * 4, attached(line))
        self.room = -1

    def put_line(self, indent: int, text: str) -> None:
        """A line, broken before each Lined operand's mark: the operand starts a C++ line of its
        own, two levels in, recorded for its Python line, so that an error in it is reported there
        (a compiler gives an operation the line where it starts)."""
        text = respell(text)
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

    def close(self, indent: int, text: str) -> None:
        """A closing brace: words never stand behind one."""
        self.put_line(indent, text)
        self.room = -1

    def comment(self, indent: int, lines: list[str]) -> None:
        for text in lines:
            self.comment_text(indent, comment_line(text))


@dataclass
class FnConstant:
    """A function body's fn_: the name in it (a C++ string literal's text), its def line, and
    whether it is a generator's machine function (its fn_ is [[maybe_unused]])."""

    name: str
    def_line: int
    machine: bool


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


# -- what stands behind a statement -----------------------------------------------------------

# What a function does for the runtime between its statements, in few words (snakehead/check.hpp, roots.hpp), printed
# behind the statement it belongs to (docs/design/readable-cpp.md).


@dataclass
class Keep:
    """A local into its slot."""

    name: str


@dataclass
class Drop:
    """A slot emptied."""

    name: str


@dataclass
class Checked:
    line: int


@dataclass
class Gc:
    pass


@dataclass
class Poll:
    line: int


@dataclass
class Other:
    text: str


Word: TypeAlias = Keep | Drop | Checked | Gc | Poll | Other


@dataclass
class MachineExit:
    """How a test leaves a generator's machine: the line of its traceback entry, if it adds one."""

    line: int | None


def leaves(b: list[Stmt]) -> bool:
    if len(b) != 2:
        return False
    match b[0].st:
        case ExprS(Bin("=", Id("state"), Id("-1"))):
            match b[1].st:
                case Return(Call(Id("snakehead::raised_out"), [Id("this")])):
                    return True
                case _:
                    return False
        case _:
            return False


def leaves_machine(b: list[Stmt]) -> MachineExit | None:
    if len(b) == 3:
        match b[0].st:
            case ExprS(Call(Id("snakehead::tb_here"), [Id("&fn_"), Line(line)])) if leaves(b[1:]):
                return MachineExit(line)
            case _:
                return None
    return MachineExit(None) if leaves(b) else None


def called(name: str, args: list[Expr]) -> list[Word]:
    return [Other(name + "(" + exprs(args) + ")")]


def shadow_words(e: Expr, f: str, args: list[Expr]) -> list[Word] | None:
    """The words of a call of the shadow stack's."""
    r = root_store(e)
    if r is not None:
        name = slot_name(r.slot)
        match r.value:
            case Id(v) if v == name:
                return [Keep(v)]
            case Call(Id("snakehead::Int"), []):
                return [Drop(name)]
            case Bin(op, Id(_), _) if assigns(op):
                return None
            case _:
                return [Other("SNK_KEEP_AS(" + name + ", " + expr(r.value) + ")")]
    k = slot_of("unroot", f)
    if k is not None:
        return [Drop(slot_name(k))]
    k = slot_of("root_moved", f)
    if k is not None and len(args) == 2:
        match args[1]:
            case Id(v) if v == slot_name(k):
                return [Other("SNK_KEEP_MOVED(" + v + ")")]
            case _:
                pass
    what = f[len(SHADOW_NS) :]
    if what == "safe_point":
        return [Gc()]
    if what == "safe_point_with":
        return called("SNK_GC_WITH", args)
    if what == "safe_point_big":
        return called("SNK_GC_BIG", args)
    if what == "safe_point_big_with":
        return called("SNK_GC_BIG_WITH", args)
    return called(f, args)


def words(x: Stmt) -> list[Word] | None:
    """The words of a statement that is nothing of the program's; none for one of the program's."""
    match x.st:
        case TestS(TCheck(line)):
            return [Checked(line)]
        case TestS(TPass()):
            return [Other("SNK_PASS()")]
        case TestS(TSafepoint(line)):
            return [Poll(line)]
        case ExprS(Call(Id(f), args) as e):
            if f.startswith(SHADOW_NS):
                return shadow_words(e, f, args)
            if not args and (f == "snakehead::expect_none_left" or f == "snakehead::expect_only_exit_left"):
                return called(f, [])
            return None
        case If(Call(Id("snakehead::raised"), []), body, []):
            leaving = leaves_machine(body)
            if leaving is None:
                return None
            if leaving.line is None:
                return [Other("SNK_LEAVE_PASS()")]
            return [Other(f"SNK_LEAVE_CHECK({source_line(leaving.line)})")]
        case If(Un("!", Call(Id("SNK_POLLED"), [])), body, []):
            leaving = leaves_machine(body)
            return [Other("SNK_LEAVE_POLL()")] if leaving is not None and leaving.line is None else None
        case _:
            return None


def name_of(w: Word, like: Word) -> str | None:
    """The local of a word of the same kind."""
    match w:
        case Keep(name) if isinstance(like, Keep):
            return name
        case Drop(name) if isinstance(like, Drop):
            return name
        case _:
            return None


def word_texts(ws: list[Word], room: int) -> list[str]:
    """The words' text, one string for each: neighbours joined (up to eight locals, in room columns), and
    the two pairs."""
    out: list[str] = []
    i = 0
    while i < len(ws):
        w = ws[i]
        after = ws[i + 1] if i + 1 < len(ws) else None
        i += 1
        match w:
            case Keep(name) | Drop(name):
                text = ("SNK_KEEP(" if isinstance(w, Keep) else "SNK_DROP(") + name
                n = 1
                while i < len(ws) and n < 8:
                    more = name_of(ws[i], w)
                    if more is None or byte_len(text) + 2 + byte_len(more) + 2 > room:
                        break
                    text += ", " + more
                    n += 1
                    i += 1
                out.append(text + ");")
            case Checked(line):
                if isinstance(after, Gc):
                    out.append(f"SNK_CHECK_GC({source_line(line)});")
                    i += 1
                else:
                    out.append(f"SNK_CHECK({source_line(line)});")
            case Gc():
                if isinstance(after, Poll):
                    out.append(f"SNK_GC_POLL({source_line(after.line)});")
                    i += 1
                else:
                    out.append("SNK_GC();")
            case Poll(line):
                out.append(f"SNK_POLL({source_line(line)});")
            case Other(text):
                out.append(text + ";")
    return out


def behind(o: Out, ind: int, src: int | None, ws: list[Word], first: str = "") -> None:
    """Words behind the last line, where they all fit there; else on lines of their own, two levels in.
    first: a text before them."""
    for k, w in enumerate(ws):
        if k > 0 and isinstance(w, Other) and w.text.startswith("SNK_ROOTS"):
            # a frame of roots, a long word, does not take those before it to its line
            behind(o, ind, src, ws[:k], first)
            behind(o, ind, src, ws[k:])
            return
    indent = (ind + 2) * 4
    texts = word_texts([Other(respell(w.text)) if isinstance(w, Other) else w for w in ws], room_at(indent))
    if first != "":
        texts = [respell(first)] + texts
    if not texts:
        return
    text = " ".join(texts)
    if 2 + byte_len(text) <= o.room:
        o.extend_line("  " + text)
        return
    o.record(src)
    lines: list[str] = []
    cur = texts[0]
    for t in texts[1:]:
        if byte_len(cur) + 1 + byte_len(t) <= room_at(indent):
            cur += " " + t
        else:
            lines.append(cur)
            cur = t
    lines.append(cur)
    for line in lines:
        o.put_line(ind + 2, line)


@dataclass
class RootsAt:
    """The frame of roots, SNK_ROOTS(...) as text, and where the statements after it start."""

    text: str
    after: int


def roots_of(body: list[Stmt], at: int) -> RootsAt | None:
    """SNK_ROOTS(context, T0, T1, ...) of the tree at body[at], and the stores after it, to its
    elements by name. A slot whose local is stored at once is its bare name, which gives the type."""
    if at >= len(body):
        return None
    context = ""
    types: list[str] = []
    match body[at].st:
        case ExprS(Call(Id("SNK_ROOTS"), args)) if args:
            context = expr(args[0])
            types = [expr(t) for t in args[1:]]
        case _:
            return None
    bare: set[int] = set()
    i = at + 1
    while i < len(body):
        r: RootStore | None = None
        match body[i].st:
            case ExprS(e):
                r = root_store(e)
            case _:
                pass
        if r is None or types[r.slot].startswith(SHADOW_NS + "Erased"):
            break
        match r.value:
            case Id(v) if v == slot_name(r.slot):
                bare.add(r.slot)
            case _:
                break
        i += 1
    elements = [slot_name(k) if k in bare else f"({t}) {slot_name(k)}" for k, t in enumerate(types)]
    name = "SNK_ROOTS"
    if len(elements) > 64:
        name = "SNK_ROOTS_GROUPS"
        elements = ["(" + ", ".join(elements[k : k + 64]) + ")" for k in range(0, len(elements), 64)]
    if context != "depth_.context()":
        name += "_IN"
        elements = [context] + elements
    return RootsAt(name + "(" + ", ".join(elements) + ")", i)


class SlotNames:
    """The names of the slots of a function: each its local's, with a number after it where another
    slot has it (a with's `as` value may have a local's name)."""

    def __init__(self) -> None:
        self.names: dict[int, str] = {}
        self.taken: set[str] = set()

    def name(self, k: int, v: str) -> None:
        if k in self.names or not is_name(v):
            return
        n = v
        i = 1
        while n in self.taken:
            i += 1
            n = f"{v}_{i}"
        self.taken.add(n)
        self.names[k] = n

    def exprs(self, es: list[Expr]) -> None:
        for e in es:
            self.expr(e)

    def expr(self, e: Expr) -> None:
        r = root_store(e)
        if r is not None:
            match r.value:
                case Id(v) | Bin(_, Id(v), _):
                    self.name(r.slot, v)
                case _:
                    pass
        match e:
            case Id() | Line() | Rows():
                pass
            case Call(f, args):
                self.expr(f)
                self.exprs(args)
            case Bin(_, a, b) | Index(a, b):
                self.expr(a)
                self.expr(b)
            case Un(_, a) | Dot(a, _) | Arrow(a, _) | Post(_, a) | Lined(_, a):
                self.expr(a)
            case Cond(c, a, b):
                self.expr(c)
                self.expr(a)
                self.expr(b)
            case Braced(_, items):
                self.exprs(items)

    def block(self, body: list[Stmt]) -> None:
        for x in body:
            self.stmt(x)

    def stmt(self, x: Stmt) -> None:
        match x.st:
            case DeclS(_, _, Eq(e)):
                self.expr(e)
            case DeclS(_, _, Brace(es)):
                self.exprs(es)
            case ExprS(e) | TestS(TRequire(e, _)) | TestS(TRaise(e, _)):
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
            case While(c, a) | Switch(c, a) | ForEach(_, _, c, a):
                self.expr(c)
                self.block(a)
            case For(_, _, start, c, step, a):
                self.exprs([start, c, step])
                self.block(a)
            case Block(a):
                self.block(a)
            case TryGuard(a, clauses, otherwise, finally_):
                self.block(a)
                for h in clauses:
                    self.block(h.body)
                self.block(otherwise if otherwise is not None else [])
                self.block(finally_ if finally_ is not None else [])
            case WithGuard(m, _, _, a, b, _):
                self.expr(m)
                self.block(a)
                self.block(b)
            case _:
                pass


# -- statements -------------------------------------------------------------------------------

# Whether the function being printed names its frame (SNK_FRAME, SNK_LIB_FRAME), which its guards' blocks then use.
framed = False


@dataclass
class FrameLine:
    """SNK_FRAME(T) or SNK_LIB_FRAME(T)."""

    macro: str
    ret: str


def frame_line(x: Stmt) -> FrameLine | None:
    match x.st:
        case ExprS(Call(Id(f), [Id(ret)])) if f == "SNK_FRAME" or f == "SNK_LIB_FRAME":
            return FrameLine(f, ret)
        case _:
            return None


def block_body(b: list[Stmt]) -> list[Stmt]:
    """A guard's block without its lambda's own frame, where the function has one: the words of
    check.hpp say what a test in a block returns."""
    if b and framed:
        f = frame_line(b[0])
        if f is not None and f.ret == "void":
            return b[1:]
    return b


@dataclass
class Clause:
    """A clause of a guard: its word, its block."""

    head: str
    body: list[Stmt]


def except_clause(c: ExceptClause) -> Clause:
    if not c.classes or macro_arg(c.classes[0]) != c.classes[0]:
        raise ValueError("Emit: an except clause of no class, or of one with a comma in its name")
    name = ", " + c.name if c.name is not None else ""
    if len(c.classes) == 1:
        return Clause(f"SNK_EXCEPT({c.classes[0]}{name})", c.body)
    return Clause(f"SNK_EXCEPT_OF({c.classes[0]}, ({', '.join(c.classes[1:])}){name})", c.body)


def stmt(o: Out, ind: int, x: Stmt) -> None:
    st = x.st
    if not isinstance(st, (Comment, Blank)):
        o.record(x.src)
    match st:
        case Comment(lines):
            o.comment(ind, lines)
        case Blank():
            o.blank_line()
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
            ws = words(then)
            if ws is not None:
                for text in word_texts(ws, WIDTH):
                    o.put_line(ind + 1, text)
            else:
                stmt(o, ind + 1, then)
        case TestS(TRequire(ok, line)):
            o.put_line(ind, f"SNK_REQUIRE({macro_arg(expr(ok))}, {source_line(line)});")
        case TestS(TRaise(value, line)):
            o.put_line(ind, f"SNK_RAISE({macro_arg(expr(value))}, {source_line(line)});")
        case TestS():
            ws = words(x)
            behind(o, ind, x.src, ws if ws is not None else [])
        case If(cond, body, otherwise):
            if not otherwise:
                leaving = leaves_machine(body)
                if leaving is not None and leaving.line is not None:
                    match cond:
                        case Un("!", ok):
                            o.put_line(ind, f"SNK_LEAVE_REQUIRE({macro_arg(expr(ok))}, {source_line(leaving.line)});")
                            return
                        case _:
                            pass
            o.put_line(ind, "if (" + expr(cond) + ") {")
            block(o, ind + 1, body)
            else_part(o, ind, otherwise)
        case While(cond, body):
            o.put_line(ind, "while (" + expr(cond) + ") {")
            block(o, ind + 1, body)
            o.close(ind, "}")
        case For(var_type, var, start, cond, step, body):
            # no variable: no initialisation (`for (; i < e; ++i)`, a strip-mined loop's inner loop)
            first = ""
            if var != "":
                first = (var_type + " " if var_type is not None else "") + var + " = " + expr(start)
            o.put_line(ind, "for (" + first + "; " + expr(cond) + "; " + expr(step) + ") {")
            block(o, ind + 1, body)
            o.close(ind, "}")
        case ForEach(type_name, name, value, body):
            o.put_line(ind, "for (" + type_name + " " + name + " : " + expr(value) + ") {")
            block(o, ind + 1, body)
            o.close(ind, "}")
        case Block(body):
            o.put_line(ind, "{")
            block(o, ind + 1, body)
            o.close(ind, "}")
        case Switch(value, body):
            o.put_line(ind, "switch (" + expr(value) + ") {")
            block(o, ind + 1, body)
            o.close(ind, "}")
        case Case(label):
            o.put_line(max(0, ind - 1), label)
        case TryGuard():
            try_guard(o, ind, st, "} SNK_END_GUARD")
        case WithGuard():
            with_guard(o, ind, st)


def guard_part(o: Out, ind: int, body: list[Stmt]) -> None:
    """A guard's block. (The line of its head is the function's own, which calls snakehead::try_: the
    lambda's start under it.)"""
    first = o.line
    o.room = -1
    block(o, ind + 1, block_body(body))
    o.records.append(LambdaRecord(first, o.line))


def try_guard(o: Out, ind: int, g: TryGuard, end: str) -> None:
    clauses = [except_clause(c) for c in g.excepts]
    if g.otherwise is not None:
        clauses.append(Clause("SNK_ELSE", g.otherwise))
    if g.finally_ is not None:
        clauses.append(Clause("SNK_FINALLY", g.finally_))
    o.put_line(ind, "SNK_TRY {")
    guard_part(o, ind, g.body)
    for c in clauses:
        o.put_line(ind, "} " + c.head + " {")
        guard_part(o, ind, c.body)
    o.put_line(ind, end)


def with_guard(o: Out, ind: int, g: WithGuard) -> None:
    param = g.type_name + (" " + g.name if g.name is not None else "")
    asked = bool(g.suppressed)
    line = source_line(g.line)
    named = line > 0 or not src_lines
    first = o.line
    if named:
        o.put_line(ind, f"{'SNK_WITH_ASKED' if asked else 'SNK_WITH'}({macro_arg(expr(g.manager))}, {line}, {param}) {{")
    else:
        o.put_line(ind, f"{'if (' if asked else ''}snakehead::with_({expr(g.manager)}, [&]({param}) {{")
    o.room = -1
    block(o, ind + 1, block_body(g.body) if named else g.body)
    o.records.append(LambdaRecord(first, o.line))
    if named:
        o.put_line(ind, "} SNK_SUPPRESSED {" if asked else "} SNK_END_WITH")
    else:
        o.put_line(ind, "})) {" if asked else "});")
    if asked:
        block(o, ind + 1, g.suppressed)
        o.close(ind, "}")


def else_part(o: Out, ind: int, otherwise: list[Stmt]) -> None:
    if not otherwise:
        o.close(ind, "}")
        return
    if len(otherwise) == 1:
        x = otherwise[0]
        match x.st:
            case If(cond, body, rest) if words(x) is None and leaves_machine(body) is None:
                o.record(x.src)
                o.put_line(ind, "} else if (" + expr(cond) + ") {")
                block(o, ind + 1, body)
                else_part(o, ind, rest)
                return
            case _:
                pass
    o.put_line(ind, "} else {")
    block(o, ind + 1, otherwise)
    o.close(ind, "}")


@dataclass
class WordsAt:
    """The words of the statements from a place on, the first one's src, and where the others start."""

    words: list[Word]
    src: int | None
    after: int


def words_at(body: list[Stmt], at: int) -> WordsAt:
    """The words the statements start with from at on, and where those after them start."""
    out = WordsAt([], None, at)
    while out.after < len(body):
        roots = roots_of(body, out.after)
        if roots is not None:
            out.words.append(Other(roots.text))
            if out.after == at:
                out.src = body[at].src
            out.after = roots.after
            continue
        ws = words(body[out.after])
        if ws is None:
            break
        if out.after == at:
            out.src = body[at].src
        out.words.extend(ws)
        out.after += 1
    return out


def is_layout(x: Stmt) -> bool:
    return isinstance(x.st, (Comment, Blank))


def words_first(body: list[Stmt]) -> list[Stmt]:
    """Comments that stand before words are the next statement's: the words come first."""
    out: list[Stmt] = []
    held: list[Stmt] = []
    i = 0
    while i < len(body):
        x = body[i]
        if is_layout(x):
            held.append(x)
            i += 1
            continue
        if held:
            ws = words_at(body, i)
            out.extend(body[i : ws.after])
            out.extend(held)
            held = []
            i = ws.after
            continue
        out.append(x)
        i += 1
    return out + held


def block(o: Out, ind: int, body: list[Stmt]) -> None:
    """The statements of a block, each with the words that follow it behind it."""
    body = words_first(body)
    i = 0
    while i < len(body):
        ws = words_at(body, i)
        if ws.after > i:
            behind(o, ind, ws.src, ws.words)
            i = ws.after
            continue
        x = body[i]
        i += 1
        match x.st:
            case ExprS(e):
                r = root_store(e)
                if r is not None:
                    # x = e, its value into x's slot
                    stmt(o, ind, Stmt(ExprS(r.value), x.src))
                    ws = words_at(body, i)
                    own: list[Word] = [assigned_word(r)]
                    behind(o, ind, x.src, own + ws.words)
                    i = ws.after
                    continue
            case TryGuard() as g if i < len(body) and is_pass(body[i]):
                # a guard after which the pending exception is passed on
                o.record(x.src)
                try_guard(o, ind, g, "} SNK_END_TRY")
                i += 1
                continue
            case _:
                pass
        stmt(o, ind, x)


def assigned_word(r: RootStore) -> Word:
    name = slot_name(r.slot)
    match r.value:
        case Bin(_, Id(v), _):
            return Keep(v) if v == name else Other("SNK_KEEP_AS(" + name + ", " + v + ")")
        case _:
            return Keep(name)


def is_pass(x: Stmt) -> bool:
    match x.st:
        case TestS(TPass()):
            return True
        case _:
            return False


# -- a function's body ------------------------------------------------------------------------


@dataclass
class Head:
    """A function's head (its frame in a traceback, what a failed test returns, its depth, its roots)
    and the statements after it."""

    lines: list[str]
    body: list[Stmt]


def head_arg(e: Expr) -> str:
    match e:
        case Line(line):
            return str(source_line(line))
        case _:
            return expr(e)


def head_of(body: list[Stmt]) -> Head:
    i = 0
    fn = False
    machine = False
    where = ""  # the Python name and line
    if i < len(body):
        match body[i].st:
            case DeclS(type_name, "fn_", Brace([name, Id("snk_file_"), line])):
                fn = True
                machine = type_name.startswith("[[maybe_unused]]")
                where = head_arg(name) + ", " + head_arg(line)
                i += 1
            case _:
                pass
    frame = frame_line(body[i]) if i < len(body) else None
    enter = ""
    if frame is not None:
        i += 1
        if i < len(body):
            match body[i].st:
                case ExprS(Call(Id(f), [])) if f == "SNK_ENTER" or f == "SNK_ENTER_POLL":
                    enter = f
                    i += 1
                case _:
                    pass
    lines: list[str] = []
    if frame is not None:
        if fn and frame.macro == "SNK_FRAME":
            word = {"SNK_ENTER": "SNK_DEF", "SNK_ENTER_POLL": "SNK_DEF_RECURSIVE", "": "SNK_DEF_LEAF"}[enter]
            lines = [f"{word}({where}, {frame.ret});"]
        elif not fn and frame.macro == "SNK_LIB_FRAME" and enter != "":
            lines = [f"{'SNK_LIB_DEF' if enter == 'SNK_ENTER' else 'SNK_LIB_DEF_RECURSIVE'}({frame.ret});"]
        elif not fn and enter == "":
            lines = [f"{frame.macro}({frame.ret});"]
    elif fn and machine:
        lines = [f"SNK_PART_OF({where});"]
    rest = body[i:] if lines else body
    # the roots right under it, before the comment of the first statement
    k = 0
    while k < len(rest) and is_layout(rest[k]):
        k += 1
    roots = roots_of(rest, k)
    if roots is not None:
        return Head(lines + [roots.text + ";"], rest[:k] + rest[roots.after :])
    return Head(lines, rest)


def func_body(o: Out, ind: int, body: list[Stmt]) -> None:
    global slot_names, framed
    names = SlotNames()
    names.block(body)
    slot_names = names.names
    framed = any(frame_line(x) is not None for x in body)
    head = head_of(body)
    if head.lines:
        o.put_line(ind, head.lines[0])
        for t in head.lines[1:]:
            if 2 + byte_len(respell(t)) <= o.room:
                behind(o, ind, None, [], t)
            else:
                o.put_line(ind, t)
        # the words before the first statement are the head's
        ws = words_at(head.body, 0)
        behind(o, ind, None, ws.words)
        i = ws.after
        while i < len(head.body) and isinstance(head.body[i].st, Blank):
            i += 1
        if i < len(head.body):
            o.blank_line()
        block(o, ind, head.body[i:])
    else:
        block(o, ind, head.body)
    slot_names = {}


# -- declarations -----------------------------------------------------------------------------


def signature(f: Func) -> str:
    return (f.ret + " " if f.ret != "" else "") + f.name + "(" + ", ".join(f.params) + ")" + f.qual


def func(o: Out, ind: int, inline: bool, f: Func) -> None:
    o.comment(ind, f.comment)
    o.record(f.src)
    sig = respell(f.prefix + signature(f))
    if not f.inits and not f.body and f.ret == "":
        o.put_line(ind, sig + " {}")
        return
    if inline and not f.inits and len(f.body) == 1:
        x = f.body[0]
        match x.st:
            case Return(value) if value is not None:
                text = respell("return " + expr(value) + ";")
                if byte_len(sig) + byte_len(text) + ind * 4 + 6 <= WIDTH:
                    o.record(x.src)
                    o.put_line(ind, sig + " { " + text + " }")
                    return
            case _:
                pass
    inits = [respell(m.name + "(" + expr(m.value) + ")") for m in f.inits]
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
    func_body(o, ind + 1, f.body)
    c = fn_constant(f.body)
    if c is not None:
        o.records.append(FuncRecord(first, o.line, c.def_line, c.name, c.machine))
    o.put_line(ind, "}")


def tables(gc_type: str, descriptor: str) -> str | None:
    """A class's tables (Lower.Decls) with the words of check.hpp, where they are the usual ones: the
    texts of its GcType and its Descriptor."""
    c = gc_type.removeprefix("const snakehead::GcType ").split(" ")[0].split("{")[0]
    if not c.endswith("::gc_type"):
        return None
    c = c.removesuffix("::gc_type")
    head = f"const snakehead::Descriptor {c}::descriptor{{"
    if not is_name(c) or not descriptor.startswith(head):
        return None
    gc = f"const snakehead::GcType {c}::gc_type{{sizeof({c}), &snakehead::trace_object<{c}>, nullptr, "
    gc_end = f", 0, &{c}::descriptor}};"
    tail = f"snakehead::Kind::Class, 0, snakehead::object_offset_of<{c}>}};"
    parts = descriptor[len(head) :].split(",")
    name = parts[0]
    if not is_quoted(name):
        return None
    if gc_type == gc + "true" + gc_end:
        if descriptor == f"{head}{name}, nullptr, &{c}::gc_type, nullptr, 0, {tail}":
            return f"SNK_GENERATOR_TABLES({c}, {name});"
        return None
    if gc_type == gc + "false" + gc_end and len(parts) > 4 and parts[1] == " nullptr" and is_quoted(parts[3][1:]):
        md = parts[3][1:]
        if descriptor == f"{head}{name}, nullptr, &{c}::gc_type, {md}, snakehead::type_id({md}, {name}), {tail}":
            return f"SNK_CLASS_TABLES({c}, {name}, {md});"
    return None


def is_quoted(s: str) -> bool:
    return len(s) >= 2 and s[0] == '"'


def decls_in(o: Out, ind: int, ds: list[Decl]) -> None:
    i = 0
    while i < len(ds):
        d = ds[i]
        i += 1
        if i < len(ds):
            after = ds[i]
            if isinstance(d, DText) and isinstance(after, DText):
                t = tables(d.text, after.text)
                if t is not None:
                    o.put_line(ind, t)
                    i += 1
                    continue
        decl(o, ind, d)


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
            decls_in(o, ind, decls)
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
    code = [line for line in o.text().split("\n") if line.strip() != "" and not line.strip().startswith("//")]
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
