# SPDX-License-Identifier: MIT
"""The lexer (compiler/ocaml/src/syntax/lexer.ml): indentation (INDENT, DEDENT, NEWLINE), implicit line joining
inside brackets, numbers, strings with their escapes, and f-strings, whose replacement fields are tokens of the
same source, so that their locations are right. The source is bytes, as the OCaml reads it: a column is a byte's
offset from the start of its line.

A field's tokens stand in its f-string's token, with the expression they are where the parser asks for it: it is then
parsed at once, so an error of the parser in a field comes before an error of the lexer after it."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass

from syntax.pyast import Expr


class LexError(Exception):
    """An error of the source: its place (lines from 1, columns from 0) and its text."""

    def __init__(self, line: int, col: int, end_line: int, end_col: int, text: str) -> None:
        super().__init__(text)
        self.line = line
        self.col = col
        self.end_line = end_line
        self.end_col = end_col
        self.text = text


@dataclass(slots=True)
class Literal:
    """The text between an f-string's fields."""

    text: bytes


@dataclass(slots=True)
class FieldPart:
    """A replacement field: its expression's tokens, the expression (None: nothing parses them), its conversion (the
    character's code, -1: none) and its format spec's parts (None: no spec)."""

    tokens: list[Token]
    value: Expr | None
    conversion: int
    spec: list[Part] | None


Part = Literal | FieldPart


@dataclass(slots=True)
class Token:
    """`kind`: the name of the parser's token. `what`: of a NUMBER int, float or imag, of a STRING str or bytes, of an
    AUGASSIGN its operator. `text`: a NAME, an int's decimal digits, a float's literal without underscores, a
    string's value (a str's in UTF-8). `parts`: an FSTRING's."""

    kind: str
    what: str
    text: bytes
    parts: list[Part]
    line: int
    col: int
    end_line: int
    end_col: int


@dataclass(slots=True)
class Comment:
    """Kept beside the tokens, for a formatter: from its # to the end of the line."""

    line: int
    col: int
    end_line: int
    end_col: int
    text: bytes


KEYWORDS = {
    b.encode("ascii"): b.upper()
    for b in (
        "False None True and as assert async await break class continue def del elif else except finally for from global "
        "if import in is lambda nonlocal not or pass raise return try while with yield"
    ).split()
}

AUGMENTED = {
    "**=": "Pow",
    "//=": "FloorDiv",
    ">>=": "RShift",
    "<<=": "LShift",
    "+=": "Add",
    "-=": "Sub",
    "*=": "Mult",
    "/=": "Div",
    "%=": "Mod",
    "&=": "BitAnd",
    "|=": "BitOr",
    "^=": "BitXor",
    "@=": "MatMult",
}

PLAIN = {
    "...": "ELLIPSIS",
    "**": "DSTAR",
    "//": "DSLASH",
    ">>": "RSHIFT",
    "<<": "LSHIFT",
    "<=": "LESSEQ",
    ">=": "GREATEREQ",
    "==": "EQEQ",
    "!=": "NOTEQ",
    "->": "ARROW",
    ":=": "COLONEQUAL",
    "+": "PLUS",
    "-": "MINUS",
    "*": "STAR",
    "/": "SLASH",
    "%": "PERCENT",
    "&": "AMPER",
    "|": "VBAR",
    "^": "CIRCUMFLEX",
    "~": "TILDE",
    "<": "LESS",
    ">": "GREATER",
    "(": "LPAR",
    ")": "RPAR",
    "[": "LSQB",
    "]": "RSQB",
    "{": "LBRACE",
    "}": "RBRACE",
    ",": "COMMA",
    ":": "COLON",
    ";": "SEMI",
    ".": "DOT",
    "=": "EQUAL",
    "@": "AT",
}


def spelled(s: str) -> int:
    """An operator as a number: its characters' codes, the first the lowest."""
    n = 0
    for c in reversed(s):
        n = n << 8 | ord(c)
    return n


# An operator's number to its token's kind and what
OPERATORS = {spelled(s): (k, "") for s, k in PLAIN.items()} | {spelled(s): ("AUGASSIGN", op) for s, op in AUGMENTED.items()}

# What cannot follow `match` or `case` where it heads a statement
NOT_HEADED = {
    k: True
    for k in (
        "COLON EQUAL AUGASSIGN DOT COMMA RPAR RSQB RBRACE SEMI NEWLINE EOF IF ELSE AND OR IN IS AS COLONEQUAL VBAR AMPER "
        "CIRCUMFLEX LSHIFT RSHIFT SLASH DSLASH PERCENT AT LESS GREATER LESSEQ GREATEREQ EQEQ NOTEQ ARROW"
    ).split()
}

ESCAPES = {
    ord("\\"): 0x5C,
    ord("'"): 0x27,
    ord('"'): 0x22,
    ord("a"): 7,
    ord("b"): 8,
    ord("f"): 12,
    ord("n"): 10,
    ord("r"): 13,
    ord("t"): 9,
    ord("v"): 11,
}

NUL = 0
TAB = 9
LF = 10
FF = 12
CR = 13
SPACE = 0x20
BANG = 0x21
DQUOTE = 0x22
HASH = 0x23
QUOTE = 0x27
DOT = 0x2E
ZERO = 0x30
COLON = 0x3A
EQUAL = 0x3D
BACKSLASH = 0x5C
UNDERSCORE = 0x5F
LBRACE = 0x7B
RBRACE = 0x7D


def is_digit(c: int) -> bool:
    return 0x30 <= c <= 0x39


def is_ident_start(c: int) -> bool:
    return 0x61 <= c <= 0x7A or 0x41 <= c <= 0x5A or c == UNDERSCORE or c >= 0x80


def is_ident_char(c: int) -> bool:
    return 0x61 <= c <= 0x7A or 0x41 <= c <= 0x5A or 0x30 <= c <= 0x39 or c == UNDERSCORE or c >= 0x80


def is_hex(c: int) -> bool:
    return 0x30 <= c <= 0x39 or 0x61 <= c <= 0x66 or 0x41 <= c <= 0x46


def char_literal(c: int) -> str:
    """A character as OCaml writes it (its format's %C)."""
    match c:
        case 0x27:
            return "'\\''"
        case 0x5C:
            return "'\\\\'"
        case 8:
            return "'\\b'"
        case 9:
            return "'\\t'"
        case 10:
            return "'\\n'"
        case 13:
            return "'\\r'"
        case _:
            return f"'{chr(c)}'" if 0x20 <= c < 0x7F else f"'\\{c:03d}'"


def add_utf8(buf: bytearray, cp: int) -> None:
    """A code point in UTF-8, a surrogate as the three bytes it would have."""
    if cp < 0x80:
        buf.append(cp)
    elif cp < 0x800:
        buf.append(0xC0 | cp >> 6)
        buf.append(0x80 | cp & 0x3F)
    elif cp < 0x10000:
        buf.append(0xE0 | cp >> 12)
        buf.append(0x80 | cp >> 6 & 0x3F)
        buf.append(0x80 | cp & 0x3F)
    else:
        buf.append(0xF0 | cp >> 18)
        buf.append(0x80 | cp >> 12 & 0x3F)
        buf.append(0x80 | cp >> 6 & 0x3F)
        buf.append(0x80 | cp & 0x3F)


class Lexer:
    """src[start:stop]; line and bol, the offset where the line begins, locate start. `expr_mode`: an expression of
    an f-string's field, where line breaks and indentation mean nothing."""

    def __init__(
        self,
        src: bytes,
        start: int,
        stop: int,
        line: int,
        bol: int,
        expr_mode: bool,
        parse: Callable[[list[Token]], Expr] | None,
    ) -> None:
        self.src = src
        self.parse = parse
        self.stop = stop
        self.expr_mode = expr_mode
        self.i = start
        self.line = line
        self.bol = bol
        self.depth = 1 if expr_mode else 0
        self.indents = [(0, 0)]  # the columns, a tab to a multiple of 8, and a tab as one; the innermost last
        self.at_bol = not expr_mode
        self.toks: list[Token] = []
        self.last_line = line  # the end of the last token
        self.last_col = start - bol
        self.line_has_tokens = False
        self.comments: list[Comment] = []
        self.scan_only = False  # an f-string within a field's text: only its end is asked

    def peek(self, k: int) -> int:
        at = self.i + k
        return self.src[at] if at < self.stop else NUL

    def error(self, line: int, col: int, text: str) -> LexError:
        """An error from there to here."""
        return LexError(line, col, self.line, self.i - self.bol, text)

    def emit(self, kind: str, what: str, text: bytes, line: int, col: int) -> None:
        self.last_line = self.line
        self.last_col = self.i - self.bol
        self.toks.append(Token(kind, what, text, [], line, col, self.last_line, self.last_col))
        self.line_has_tokens = True

    def emit_synthetic(self, kind: str) -> None:
        line = self.last_line
        col = self.last_col
        self.toks.append(Token(kind, "", b"", [], line, col, line, col))

    def newline_at(self, k: int) -> int:
        """The length of the line break k characters on; 0: none is there."""
        c = self.peek(k)
        if c == LF:
            return 1
        if c == CR:
            return 2 if self.peek(k + 1) == LF else 1
        return 0

    def consume_newline(self, n: int) -> None:
        self.i += n
        self.line += 1
        self.bol = self.i

    # -- numbers --

    def end_of_number(self, line: int, col: int, kind: str) -> None:
        """A number followed at once by a letter, a digit or `_` (`1if x else y`): CPython 3.14 warns before a keyword
        and rejects the rest; Snakehead always rejects it (SPEC.md 7.1)."""
        c = self.peek(0)
        if c < 0x80 and is_ident_char(c):
            note = "(a SyntaxWarning in CPython before a keyword): put a space after the number"
            raise self.error(line, col, f"invalid {kind} literal {note}")

    def check_digits(self, line: int, col: int, kind: str, part: bytes, base: int, prefixed: bool) -> None:
        """An underscore only between two digits (prefixed: or right after a 0x, 0o or 0b), each digit one of the
        base's."""
        n = len(part)
        for i in range(n):
            c = part[i]
            if c == UNDERSCORE:
                if (i == 0 and not prefixed) or i == n - 1 or part[i + 1] == UNDERSCORE:
                    raise self.error(line, col, f"invalid {kind} literal")
            elif base < 10 and c - ZERO >= base:
                raise self.error(line, col, f"invalid digit '{chr(c)}' in {kind} literal")

    def digits(self, line: int, col: int) -> None:
        start = self.i
        c = self.peek(0)
        while is_digit(c) or c == UNDERSCORE:
            self.i += 1
            c = self.peek(0)
        self.check_digits(line, col, "decimal", self.src[start : self.i], 10, False)

    def based_number(self, line: int, col: int, base: int, kind: str) -> None:
        self.i += 2
        start = self.i
        c = self.peek(0)
        while c == UNDERSCORE or is_digit(c) or (base == 16 and is_hex(c)):
            self.i += 1
            c = self.peek(0)
        part = self.src[start : self.i]
        text = part.replace(b"_", b"")
        if len(text) == 0:
            raise self.error(line, col, f"invalid {kind} literal")
        self.check_digits(line, col, kind, part, base, True)
        self.end_of_number(line, col, kind)
        self.emit("NUMBER", "int", str(int(text.decode("ascii"), base)).encode("ascii"), line, col)

    def number(self) -> None:
        line = self.line
        col = self.i - self.bol
        start = self.i
        if self.peek(0) == ZERO:
            match chr(self.peek(1)):
                case "x" | "X":
                    self.based_number(line, col, 16, "hexadecimal")
                    return
                case "o" | "O":
                    self.based_number(line, col, 8, "octal")
                    return
                case "b" | "B":
                    self.based_number(line, col, 2, "binary")
                    return
                case _:
                    pass
        is_float = False
        self.digits(line, col)
        if self.peek(0) == DOT:
            is_float = True
            self.i += 1
            self.digits(line, col)
        if self.peek(0) in b"eE":
            sign = self.peek(1)
            if is_digit(sign) or (sign in b"+-" and is_digit(self.peek(2))):
                is_float = True
                self.i += 1 if is_digit(sign) else 2
                self.digits(line, col)
        text = self.src[start : self.i].replace(b"_", b"")
        if self.peek(0) in b"jJ":
            self.i += 1
            self.end_of_number(line, col, "imaginary")
            self.emit("NUMBER", "imag", text, line, col)
            return
        self.end_of_number(line, col, "decimal")
        if is_float:
            self.emit("NUMBER", "float", text, line, col)
            return
        value = text.lstrip(b"0")
        if len(value) > 0 and text[0] == ZERO:
            why = "leading zeros in decimal integer literals are not permitted; use an 0o prefix for octal integers"
            raise self.error(line, col, why)
        self.emit("NUMBER", "int", value if len(value) > 0 else b"0", line, col)

    # -- strings --

    def invalid_escape(self, line: int, col: int, octal: bool, first: int, end: int) -> LexError:
        """An escape CPython 3.14 warns of, which Snakehead always rejects (SPEC.md 7.1), in CPython's words. The
        characters after the backslash are src[first:end]."""
        text = self.src[first:end].decode("utf-8", "replace")
        kind = "octal " if octal else ""
        return self.error(
            line,
            col,
            f'"\\{text}" is an invalid {kind}escape sequence (a SyntaxWarning in CPython): did you mean "\\\\{text}"? '
            "A raw string is also an option",
        )

    def hex_escape(self, line: int, col: int, n: int) -> int:
        v = 0
        for k in range(n):
            c = self.peek(k)
            if not is_hex(c):
                raise self.error(line, col, "invalid escape in string literal")
            v = v << 4 | (c - 0x30 if c <= 0x39 else (c | 0x20) - 87)
        self.i += n
        return v

    def string_char(self, line: int, col: int, buf: bytearray, triple: bool, raw: bool, is_bytes: bool) -> None:
        """One character (or escape) of a string's body into buf."""
        n = self.newline_at(0)
        if n > 0:
            if not triple:
                raise self.error(line, col, "unterminated string literal")
            buf.append(LF)
            self.consume_newline(n)
            return
        c = self.peek(0)
        if is_bytes and c >= 0x80:
            raise self.error(line, col, "bytes can only contain ASCII literal characters")
        self.i += 1
        if c != BACKSLASH:
            buf.append(c)
            return
        n = self.newline_at(0)
        if raw:
            buf.append(BACKSLASH)
            if n > 0:
                buf.append(LF)
                self.consume_newline(n)
                return
            c = self.peek(0)
            if is_bytes and c >= 0x80:
                raise self.error(line, col, "bytes can only contain ASCII literal characters")
            if self.i < self.stop:
                buf.append(c)
                self.i += 1
        elif n > 0:
            self.consume_newline(n)
        else:
            self.escape(line, col, buf, is_bytes)

    def escape(self, line: int, col: int, buf: bytearray, is_bytes: bool) -> None:
        """What follows a backslash."""
        first = self.i
        c = self.peek(0)
        self.i += 1
        known = ESCAPES.get(c)
        if known is not None:
            buf.append(known)
        elif c == 0x78:  # x
            self.code(buf, self.hex_escape(line, col, 2), is_bytes)
        elif c == 0x75 and not is_bytes:  # u
            add_utf8(buf, self.hex_escape(line, col, 4))
        elif c == 0x55 and not is_bytes:  # U
            cp = self.hex_escape(line, col, 8)
            if cp > 0x10FFFF:
                raise self.error(line, col, f"\\U{cp:08x} is not a Unicode character (the last is \\U0010ffff)")
            add_utf8(buf, cp)
        elif c == 0x4E and not is_bytes:  # N
            raise self.error(line, col, "\\N{...} escapes are not supported")
        elif 0x30 <= c <= 0x37:
            v = c - 0x30
            while self.i < first + 3 and 0x30 <= self.peek(0) <= 0x37:
                v = v * 8 + self.peek(0) - 0x30
                self.i += 1
            if v > 0o377:
                raise self.invalid_escape(line, col, True, first, self.i)
            self.code(buf, v, is_bytes)
        elif c >= 0x80:  # CPython keeps the backslash and does not warn; the character is read next
            buf.append(BACKSLASH)
            self.i = first
        else:
            raise self.invalid_escape(line, col, False, first, min(first + 1, self.stop))

    def code(self, buf: bytearray, v: int, is_bytes: bool) -> None:
        if is_bytes:
            buf.append(v & 0xFF)
        else:
            add_utf8(buf, v)

    def is_triple(self) -> bool:
        q = self.peek(0)
        return self.peek(1) == q and self.peek(2) == q

    def at_close(self, q: int, triple: bool) -> bool:
        return self.peek(0) == q and (not triple or (self.peek(1) == q and self.peek(2) == q))

    def plain_string(self, line: int, col: int, raw: bool, is_bytes: bool) -> bytes:
        q = self.peek(0)
        triple = self.is_triple()
        self.i += 3 if triple else 1
        buf = bytearray()
        while not self.at_close(q, triple):
            if self.i >= self.stop:
                raise self.error(line, col, "unterminated string literal")
            self.string_char(line, col, buf, triple, raw, is_bytes)
        self.i += 3 if triple else 1
        return bytes(buf)

    def string(self, line: int, col: int, raw: bool, is_bytes: bool) -> None:
        text = self.plain_string(line, col, raw, is_bytes)
        self.emit("STRING", "bytes" if is_bytes else "str", text, line, col)

    # -- f-strings --

    def fstring(self, line: int, col: int, raw: bool) -> list[Part]:
        q = self.peek(0)
        triple = self.is_triple()
        self.i += 3 if triple else 1
        parts = self.fstring_parts(line, col, q, triple, raw, False)
        self.i += 3 if triple else 1
        return parts

    def fstring_parts(self, line: int, col: int, q: int, triple: bool, raw: bool, in_spec: bool) -> list[Part]:
        """The parts up to the closing quote (or, for a format spec, up to the } that ends it)."""
        parts: list[Part] = []
        buf = bytearray()
        while True:
            if self.i >= self.stop:
                raise self.error(line, col, "unterminated f-string")
            c = self.peek(0)
            if in_spec and c == RBRACE:
                break
            if self.at_close(q, triple):
                if in_spec:
                    raise self.error(line, col, "f-string: expecting '}'")
                break
            if c == LBRACE:
                if self.peek(1) == LBRACE and not in_spec:
                    buf.append(LBRACE)
                    self.i += 2
                    continue
                self.i += 1
                shown, part = self.replacement_field(line, col, q, triple, raw)
                buf.extend(shown)
                if len(buf) > 0:
                    parts.append(Literal(bytes(buf)))
                    buf = bytearray()
                parts.append(part)
            elif c == RBRACE:
                if self.peek(1) != RBRACE:
                    raise self.error(line, col, "f-string: single '}' is not allowed")
                buf.append(RBRACE)
                self.i += 2
            elif c == BACKSLASH and raw and self.peek(1) in b"{}":
                # a backslash does not escape a brace in a raw one: rf"\{x}" is a backslash, then a field
                buf.append(BACKSLASH)
                self.i += 1
            else:
                self.string_char(line, col, buf, triple, raw, False)
        if len(buf) > 0:
            parts.append(Literal(bytes(buf)))
        return parts

    def nested_string(self, line: int, col: int, start: int) -> None:
        """A string literal in a field's text (which starts at `start`), passed over."""
        at = self.i
        while at > start and is_ident_char(self.src[at - 1]):
            at -= 1
        prefix = self.src[at : self.i].lower()
        if prefix == b"f" or prefix == b"rf" or prefix == b"fr":
            # its own fields may hold any quote (PEP 701)
            was = self.scan_only
            self.scan_only = True
            self.fstring(line, col, prefix != b"f")
            self.scan_only = was
        else:
            self.plain_string(line, col, True, False)

    def replacement_field(self, line: int, col: int, q: int, triple: bool, raw: bool) -> tuple[bytes, FieldPart]:
        """A field, and the text `=` shows before it (f"{x=}": "x=", then repr(x))."""
        start = self.i
        first_line = self.line
        first_bol = self.bol
        depth = 0
        end = -1  # where the expression before `=` ends
        while True:
            if self.i >= self.stop:
                raise self.error(line, col, "f-string: expecting '}'")
            c = self.peek(0)
            if c in b"([{":
                depth += 1
                self.i += 1
            elif c in b")]":
                depth -= 1
                self.i += 1
            elif c == RBRACE:
                if depth == 0:
                    break
                depth -= 1
                self.i += 1
            elif c == QUOTE or c == DQUOTE:
                self.nested_string(line, col, start)
            elif depth == 0 and (c == COLON or (c == BANG and self.peek(1) != EQUAL)):
                break
            elif (
                c == EQUAL and depth == 0 and self.peek(1) != EQUAL and (self.i == start or self.src[self.i - 1] not in b"=!<>")
            ):
                end = self.i
                self.i += 1
                while self.i < self.stop and (self.peek(0) == SPACE or self.peek(0) == TAB):
                    self.i += 1
                break
            elif c == HASH:
                raise self.error(line, col, "f-string: comments are not allowed in replacement fields")
            else:
                n = self.newline_at(0)
                if n > 0:
                    self.consume_newline(n)
                else:
                    self.i += 1
        shown = self.src[start : self.i] if end >= 0 else b""
        debug = end >= 0
        if end < 0:
            end = self.i
        tokens: list[Token] = []
        value: Expr | None = None
        if not self.scan_only:
            tokens = tokenize_expr(self.src, start, end, first_line, first_bol, self.parse)
            parse = self.parse
            if parse is not None:
                value = parse(tokens)
        conversion = -1
        if self.peek(0) == BANG:
            conversion = self.peek(1)
            self.i += 2
            if conversion not in b"rsa":
                raise self.error(line, col, "f-string: invalid conversion character")
        spec: list[Part] | None = None
        if self.peek(0) == COLON:
            self.i += 1
            spec = self.fstring_parts(line, col, q, triple, raw, True)
        if self.peek(0) != RBRACE:
            raise self.error(line, col, "f-string: expecting '}'")
        self.i += 1
        if debug and conversion == -1 and spec is None:
            conversion = 114  # r
        return (shown, FieldPart(tokens, value, conversion, spec))

    # -- operators, words, comments --

    def operator(self) -> None:
        line = self.line
        col = self.i - self.bol
        n = 3
        found: tuple[str, str] | None = None
        while found is None and n > 0:
            if self.i + n <= self.stop:
                spelling = 0
                for k in range(n):
                    spelling |= self.src[self.i + k] << 8 * k
                found = OPERATORS.get(spelling)
            if found is None:
                n -= 1
        if found is None:
            raise self.error(line, col, f"invalid character {char_literal(self.peek(0))}")
        self.i += n
        kind, what = found
        if kind == "LPAR" or kind == "LSQB" or kind == "LBRACE":
            self.depth += 1
        elif kind == "RPAR" or kind == "RSQB" or kind == "RBRACE":
            self.depth = max(0, self.depth - 1)
        self.emit(kind, what, b"", line, col)

    def word(self) -> None:
        line = self.line
        col = self.i - self.bol
        start = self.i
        ascii_only = True
        c = self.peek(0)
        while self.i < self.stop and is_ident_char(c):
            ascii_only = ascii_only and c < 0x80
            self.i += 1
            c = self.peek(0)
        if not ascii_only:
            raise self.error(line, col, "non-ASCII identifiers are not supported")
        text = self.src[start : self.i]
        if (c == QUOTE or c == DQUOTE) and len(text) <= 2:
            match text.lower().decode("ascii"):
                case "r":
                    self.string(line, col, True, False)
                case "u":
                    self.string(line, col, False, False)
                case "b":
                    self.string(line, col, False, True)
                case "br" | "rb":
                    self.string(line, col, True, True)
                case "f" | "fr" | "rf":
                    parts = self.fstring(line, col, len(text) == 2)
                    self.emit("FSTRING", "", b"", line, col)
                    self.toks[-1].parts = parts
                case "t" | "tr" | "rt":
                    raise self.error(line, col, "template strings are not supported")
                case _:
                    self.emit_word(text, line, col)  # no prefix: `x if"a"else y`, `"a"in"abc"`
        else:
            self.emit_word(text, line, col)

    def emit_word(self, text: bytes, line: int, col: int) -> None:
        keyword = KEYWORDS.get(text)
        if keyword is None:
            self.emit("NAME", "", text, line, col)
        else:
            self.emit(keyword, "", b"", line, col)

    def comment(self) -> None:
        line = self.line
        col = self.i - self.bol
        start = self.i
        while self.i < self.stop and self.newline_at(0) == 0:
            self.i += 1
        text = self.src[start : self.i]
        self.type_comment(line, col, text)
        self.comments.append(Comment(line, col, self.line, self.i - self.bol, text))

    def type_comment(self, line: int, col: int, text: bytes) -> None:
        """A comment mypy reads (`# type: ignore`, `# type: list[int]`), which Snakehead would not: refused."""
        at = text.find(b"type:")
        while at >= 0:
            if text[:at].rstrip(b" \t").endswith(b"#"):
                if text[at + 5 :].lstrip(b" \t").startswith(b"ignore"):
                    why = "Snakehead checks every line, and mypy --strict reports an ignore it does not need"
                    raise self.error(line, col, f"`# type: ignore` is not supported: {why}")
                why = "write an annotation (mypy reads `# type:` comments; Snakehead does not)"
                raise self.error(line, col, f"type comments are not supported: {why}")
            at = text.find(b"type:", at + 1)

    # -- lines --

    def indentation(self) -> None:
        # the column with a tab to the next multiple of 8, and with a tab as one column: lines whose order the two
        # disagree on mix tabs and spaces (CPython's TabError)
        col = 0
        alt = 0
        # the column of a backslash that joins this line to the next: the statement's indentation is its own, or the
        # next line's where it stands at the start of the line (as CPython counts)
        joined = 0
        while self.i < self.stop:
            c = self.src[self.i]
            if c == SPACE:
                col += 1
                alt += 1
                self.i += 1
            elif c == TAB:
                col = (col // 8 + 1) * 8
                alt += 1
                self.i += 1
            elif c == FF:
                col = 0
                alt = 0
                self.i += 1
            elif c == BACKSLASH and self.newline_at(1) > 0:
                if joined == 0:
                    joined = col
                self.i += 1
                self.consume_newline(self.newline_at(0))
            else:
                break
        if joined > 0:
            col = joined
            alt = joined
        self.at_bol = False
        if self.i >= self.stop or self.src[self.i] in b"#\n\r":
            return  # a blank line
        here = self.i - self.bol
        mixed = "inconsistent use of tabs and spaces in indentation"
        top, alt_top = self.indents[-1]
        if col > top:
            if alt <= alt_top:
                raise self.error(self.line, here, mixed)
            self.indents.append((col, alt))
            self.emit_synthetic("INDENT")
            return
        while col < self.indents[-1][0]:
            self.indents.pop()
            self.emit_synthetic("DEDENT")
        top, alt_top = self.indents[-1]
        if col != top:
            raise self.error(self.line, here, "unindent does not match any outer indentation level")
        if alt != alt_top:
            raise self.error(self.line, here, mixed)

    def scan(self) -> None:
        while True:
            if self.at_bol and self.depth == 0 and not self.expr_mode:
                self.indentation()
            if self.i >= self.stop:
                return
            c = self.src[self.i]
            if c == SPACE or c == TAB or c == FF:
                self.i += 1
            elif is_ident_start(c):
                self.word()
            elif c == LF or c == CR:
                if self.depth == 0 and self.line_has_tokens and not self.expr_mode:
                    self.emit_synthetic("NEWLINE")
                    self.line_has_tokens = False
                self.consume_newline(self.newline_at(0))
                if self.depth == 0:
                    self.at_bol = True
            elif c == HASH:
                self.comment()
            elif c == BACKSLASH and self.newline_at(1) > 0:
                self.i += 1
                self.consume_newline(self.newline_at(0))
            elif is_digit(c) or (c == DOT and is_digit(self.peek(1))):
                self.number()
            elif c == QUOTE or c == DQUOTE:
                self.string(self.line, self.i - self.bol, False, False)
            else:
                self.operator()

    def finish(self) -> list[Token]:
        if not self.expr_mode:
            if self.line_has_tokens:
                self.emit_synthetic("NEWLINE")
            for col, _ in self.indents:
                if col > 0:
                    self.emit_synthetic("DEDENT")
        self.emit_synthetic("EOF")
        soft_keywords(self.toks)
        return self.toks


# -- soft keywords ----------------------------------------------------------------------------------------


def soft_keywords(toks: list[Token]) -> None:
    """`type` heads a type statement (PEP 695); `match` and `case` are keywords only where they head a match statement or a case clause (PEP 634): first in a
    statement, followed by something that can start an expression or a pattern, with a colon later on the line
    outside brackets and no `=` before it (`match = 1`, `match: int`, `match.x = lambda: 0` keep the names)."""
    heads: list[int] = []
    first = True
    for i, t in enumerate(toks):
        if first and t.kind == "NAME" and (t.text == b"match" or t.text == b"case") and is_head(toks, i):
            heads.append(i)
        # `type Name =`, `type Name[T] =`: no two names stand side by side elsewhere
        elif t.kind == "NAME" and t.text == b"type" and i + 2 < len(toks) and toks[i + 1].kind == "NAME":
            if toks[i + 2].kind == "EQUAL" or toks[i + 2].kind == "LSQB":
                heads.append(i)
        first = t.kind == "NEWLINE" or t.kind == "INDENT" or t.kind == "DEDENT"
    for i in heads:
        toks[i].kind = {b"match": "MATCH", b"case": "CASE", b"type": "TYPE"}[toks[i].text]
        toks[i].text = b""


def is_head(toks: list[Token], i: int) -> bool:
    n = len(toks)
    if i + 1 >= n or toks[i + 1].kind in NOT_HEADED:
        return False
    is_case = toks[i].text == b"case"
    depth = 0
    for j in range(i + 1, n):
        match toks[j].kind:
            case "NEWLINE" | "EOF":
                return False
            case "LPAR" | "LSQB" | "LBRACE":
                depth += 1
            case "RPAR" | "RSQB" | "RBRACE":
                depth = max(0, depth - 1)
            case "COLON" if depth == 0 and (is_case or (j + 1 < n and toks[j + 1].kind == "NEWLINE")):
                # a match statement's colon ends its line (`match[0]: int = 1` annotates an item)
                return True
            case "EQUAL" | "AUGASSIGN" if depth == 0:
                return False
            case _:
                pass
    return False


# -- the source as a whole ----------------------------------------------------------------------------------


def check_coding(src: bytes) -> None:
    """A source encoding other than UTF-8 (PEP 263) is not supported."""
    start = 0
    for n in range(1, 3):
        end = src.find(b"\n", start)
        if end < 0:
            end = len(src)
        text = src[start:end].lower()
        if text.strip(b" \t\n\r\x0c").startswith(b"#") and (b"coding:" in text or b"coding=" in text):
            if not (b"utf-8" in text or b"utf8" in text):
                raise LexError(n, 0, n, 0, "source encodings other than UTF-8 are not supported")
        start = end + 1
        if start > len(src):
            return


def check_utf8(src: bytes) -> None:
    """A source that is not valid UTF-8, in a string, a comment or anywhere else, is an error as in CPython: its
    message names the first byte of the bad sequence and its line. So is a null byte."""
    bad = -1
    try:
        src.decode("utf-8")
    except UnicodeDecodeError as e:
        bad = e.start
    nul = src.find(b"\0")
    if nul >= 0 and (bad < 0 or nul < bad):
        n = src[:nul].count(b"\n") + 1
        raise LexError(n, 0, n, 0, "source code cannot contain null bytes")
    if bad >= 0:
        n = src[:bad].count(b"\n") + 1
        why = "but no encoding declared; see https://peps.python.org/pep-0263/ for details"
        raise LexError(n, 0, n, 0, f"Non-UTF-8 code starting with '\\x{src[bad]:02x}' on line {n}, {why}")


def tokenize_with_trivia(src: bytes, parse: Callable[[list[Token]], Expr] | None = None) -> tuple[list[Token], list[Comment]]:
    """A module's tokens, and its comments; `parse` makes an f-string's field's tokens an expression."""
    check_coding(src)
    check_utf8(src)
    start = 3 if src.startswith(b"\xef\xbb\xbf") else 0  # a byte order mark
    lexer = Lexer(src, start, len(src), 1, start, False, parse)
    lexer.scan()
    return (lexer.finish(), lexer.comments)


def tokenize_expr(
    src: bytes, start: int, stop: int, line: int, bol: int, parse: Callable[[list[Token]], Expr] | None
) -> list[Token]:
    """src[start:stop] read as an expression (an f-string's field); line and bol locate start."""
    lexer = Lexer(src, start, stop, line, bol, True, parse)
    lexer.scan()
    return lexer.finish()
