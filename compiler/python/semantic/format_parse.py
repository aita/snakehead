# SPDX-License-Identifier: MIT
"""The little languages inside strings (compiler/ocaml/src/semantic/format_parse.ml): str.format() templates, % conversions and
format specs. The parsers read the text, in UTF-8, and give what they meet one piece at a time, so that whoever types the
values finds its errors in the order CPython would raise them; an error of the text is a FormatError at its turn."""

from __future__ import annotations

from collections.abc import Iterator
from dataclasses import dataclass


class FormatError(Exception):
    def __init__(self, text: str) -> None:
        super().__init__(text)
        self.text = text


# -- str.format() ---------------------------------------------------------------------------------------------------------


@dataclass(frozen=True)
class Text:
    text: bytes


@dataclass(frozen=True)
class Argument:
    """A field begins: its value is a numbered argument, or a named one (index -1)."""

    index: int
    name: bytes


@dataclass(frozen=True)
class Lookup:
    """Of the last field begun: .name or [key]."""

    name: bytes
    is_key: bool


@dataclass(frozen=True)
class End:
    """The last field begun ends: its conversion ("r", "s" or "") and the parts of its spec, a text or (None) the next of
    the fields ended inside it."""

    conversion: str
    spec: list[bytes | None]


Piece = Text | Argument | Lookup | End

LBRACE = 0x7B
RBRACE = 0x7D
LBRACKET = 0x5B
RBRACKET = 0x5D
LPAREN = 0x28
RPAREN = 0x29
DOT = 0x2E
BANG = 0x21
COLON = 0x3A
PERCENT = 0x25
STAR = 0x2A
ZERO = 0x30
NINE = 0x39
INDEX_LIMIT = 1 << 62  # (an int of the OCaml's)
UNCLOSED = "expected '}' before end of string"


def character(s: bytes, i: int) -> str:
    """The character of UTF-8 text that starts at byte i."""
    n = i + 1
    while n < len(s) and s[n] & 0xC0 == 0x80:
        n += 1
    return s[i:n].decode("utf-8")


class Template:
    """The parts of a "...".format() template: its literal text and its fields."""

    def __init__(self, text: bytes) -> None:
        self.text = text
        self.i = 0
        self.auto = 0
        self.numbered = False
        self.manual = False

    def pieces(self) -> Iterator[Piece]:
        s = self.text
        n = len(s)
        lit = bytearray()
        while self.i < n:
            c = s[self.i]
            if (c == LBRACE or c == RBRACE) and self.i + 1 < n and s[self.i + 1] == c:
                lit.append(c)
                self.i += 2
            elif c == RBRACE:
                raise FormatError("Single '}' encountered in format string")
            elif c == LBRACE:
                self.i += 1
                if len(lit) > 0:
                    yield Text(bytes(lit))
                    lit = bytearray()
                yield from self.field(False)
            else:
                lit.append(c)
                self.i += 1
        if len(lit) > 0:
            yield Text(bytes(lit))

    def at(self, c: int) -> bool:
        return self.i < len(self.text) and self.text[self.i] == c

    def field(self, nested: bool) -> Iterator[Piece]:
        """A field from after its "{" to its "}": name, conversion, spec (with its own fields)."""
        s = self.text
        n = len(s)
        start = self.i
        # the name; inside [...] anything but ] (CPython reads {0[a:b]} as the key 'a:b')
        in_key = False
        while self.i < n:
            c = s[self.i]
            if not in_key and c in b"!:{}":
                break
            if c == LBRACKET:
                in_key = True
            elif c == RBRACKET:
                in_key = False
            self.i += 1
        if self.i >= n or s[self.i] == LBRACE:
            raise FormatError(UNCLOSED)
        yield from self.value(s[start : self.i])
        conversion = ""
        if s[self.i] == BANG:
            if self.i + 1 >= n:
                raise FormatError("end of string while looking for conversion specifier")
            conversion = character(s, self.i + 1)
            self.i += 2
            if conversion == "a":
                raise FormatError("the conversion !a is not supported")
            if conversion != "r" and conversion != "s":
                raise FormatError(f"Unknown conversion specifier {conversion}")
        spec: list[bytes | None] = []
        if not nested and self.at(COLON):
            self.i += 1
            text = bytearray()
            while self.i < n and s[self.i] != RBRACE:
                if s[self.i] == LBRACE:
                    if len(text) > 0:
                        spec.append(bytes(text))
                        text = bytearray()
                    self.i += 1
                    yield from self.field(True)
                    spec.append(None)
                else:
                    text.append(s[self.i])
                    self.i += 1
            if len(text) > 0:
                spec.append(bytes(text))
        if not self.at(RBRACE):
            raise FormatError(UNCLOSED)
        self.i += 1
        yield End(conversion, spec)

    def value(self, name: bytes) -> Iterator[Piece]:
        """{0.x}, {p[1]}, {d[key]}: the argument, then each lookup in turn."""
        m = len(name)
        j = 0
        while j < m and name[j] != DOT and name[j] != LBRACKET:
            j += 1
        yield self.argument(name[:j])
        while j < m:
            start = j + 1
            if name[j] == DOT:
                j = start
                while j < m and name[j] != DOT and name[j] != LBRACKET:
                    j += 1
                if j == start:
                    raise FormatError("Empty attribute in format string")
                yield Lookup(name[start:j], False)
            else:
                j = name.find(b"]", start)
                if j < 0:
                    raise FormatError("Missing ']' in format string")
                if j == start:
                    raise FormatError("Empty attribute in format string")
                yield Lookup(name[start:j], True)
                j += 1
                if j < m and name[j] != DOT and name[j] != LBRACKET:
                    raise FormatError("Only '.' or '[' may follow ']' in format field specifier")

    def argument(self, name: bytes) -> Argument:
        if len(name) == 0:
            if self.manual:
                raise FormatError("cannot switch from manual field specification to automatic field numbering")
            self.numbered = True
            self.auto += 1
            return Argument(self.auto - 1, name)
        if not all(ZERO <= c <= NINE for c in name):
            return Argument(-1, name)
        if self.numbered:
            raise FormatError("cannot switch from automatic field numbering to manual field specification")
        self.manual = True
        k = int(name.decode("ascii"))
        if k >= INDEX_LIMIT:
            raise FormatError("Too many decimal digits in format string")
        return Argument(k, name)


# -- fmt % args -------------------------------------------------------------------------------------------------------------


@dataclass(frozen=True)
class Conversion:
    """One conversion of fmt % args: its key (%(name)s), its character, the format spec its flags and width amount to
    (without a type), its precision, and, where a * takes the width or the precision from the arguments, its flags as
    written ("-+ #0"): the spec is then made when the program runs."""

    key: bytes | None
    character: str
    spec: str
    precision: str | None
    star_width: bool
    star_precision: bool
    flags: str
    width: str  # as written, "" for none or a *


class Percent:
    """The parts of fmt % args, fmt a literal: its text and its conversions, in order."""

    def __init__(self, text: bytes) -> None:
        self.text = text
        self.i = 0

    def peek(self) -> int:
        return self.text[self.i] if self.i < len(self.text) else 0

    def take(self, c: int) -> bool:
        if self.peek() != c:
            return False
        self.i += 1
        return True

    def digits(self) -> str:
        start = self.i
        while ZERO <= self.peek() <= NINE:
            self.i += 1
        return self.text[start : self.i].decode("ascii")

    def pieces(self) -> Iterator[Text | Conversion]:
        s = self.text
        lit = bytearray()
        while self.i < len(s):
            c = s[self.i]
            self.i += 1
            if c != PERCENT or self.take(PERCENT):
                lit.append(c)
                continue
            made = self.conversion()
            if len(lit) > 0:
                yield Text(bytes(lit))
                lit = bytearray()
            yield made
        if len(lit) > 0:
            yield Text(bytes(lit))

    def key(self) -> bytes | None:
        """%(name): to the matching ), parentheses nesting as CPython counts them."""
        if not self.take(LPAREN):
            return None
        s = self.text
        start = self.i
        depth = 1
        while self.i < len(s):
            if s[self.i] == LPAREN:
                depth += 1
            elif s[self.i] == RPAREN:
                depth -= 1
                if depth == 0:
                    self.i += 1
                    return s[start : self.i - 1]
            self.i += 1
        raise FormatError("incomplete format key")

    def conversion(self) -> Conversion:
        key = self.key()
        given = ""
        while self.peek() in b"-+ #0":
            given += chr(self.peek())
            self.i += 1
        star_width = self.take(STAR)
        width = "" if star_width else self.digits()
        star_precision = False
        precision: str | None = None
        if self.take(DOT):
            star_precision = self.take(STAR)
            precision = "" if star_precision else self.digits()
            if precision == "" and not star_precision:
                precision = "0"
        while self.peek() in b"hlL":  # ignored, as CPython ignores them
            self.i += 1
        if self.i >= len(self.text):
            raise FormatError("incomplete format")
        c = character(self.text, self.i)
        self.i += len(c.encode("utf-8"))
        numeric = c in "diuxXoeEfFgG"
        spec = ""
        if width != "" and "-" in given:
            spec += "<"
        elif width != "" and not numeric:
            spec += ">"
        if numeric and "+" in given:
            spec += "+"
        elif numeric and " " in given:
            spec += " "
        if numeric and "#" in given and c not in "diu":
            spec += "#"
        if numeric and "0" in given and "-" not in given and width != "":
            spec += "0"
        spec += width
        if precision is not None and c not in "diuxXo":
            spec += "." + precision
        flags = "".join([f for f in "-+ #0" if f in given])
        return Conversion(key, c, spec, precision, star_width, star_precision, flags, width)


# -- format specs --------------------------------------------------------------------------------------------------------------


class Spec:
    """A format spec's fields, read as CPython reads them."""

    def __init__(self, s: str) -> None:
        self.s = s
        self.i = 0
        self.too_many = False
        self.align = ""
        self.sign = ""
        self.z = False
        self.alt = False
        self.group = ""
        self.dot = False
        self.precision = False
        self.fraction = ""  # a separator of the fraction's digits (CPython 3.14): with or without a precision
        self.type = ""
        self.rest = ""
        self.read()

    def read(self) -> None:
        s = self.s
        # a fill then an alignment, or an alignment
        if len(s) > 1 and s[1] in "<>=^":
            self.align = s[1]
            self.i = 2
        else:
            self.align = self.take("<>=^")
        self.sign = self.take("+- ")
        self.z = self.take("z") != ""
        self.alt = self.take("#") != ""
        self.take("0")  # zero padding: allowed for every type (a str's stays left-aligned)
        self.digits()
        self.group = self.take(",_")
        self.dot = self.take(".") != ""
        if self.dot:
            self.precision = self.digits()
            self.fraction = self.take(",_")
        self.type = s[self.i : self.i + 1]
        self.rest = s[self.i + 1 :]

    def take(self, among: str) -> str:
        if self.i < len(self.s) and self.s[self.i] in among:
            self.i += 1
            return self.s[self.i - 1]
        return ""

    def digits(self) -> bool:
        start = self.i
        while self.i < len(self.s) and self.s[self.i] in "0123456789":
            self.i += 1
        # a width or precision above sys.maxsize: CPython's parse stops there
        if self.i > start and int(self.s[start : self.i]) >= 1 << 63:
            self.too_many = True
        return self.i > start


FLOAT_TYPES = "eEfFgGn%"
INT_TYPES = "bcdoxXn"


def spec_error(kind: str, s: str) -> str:
    """What is wrong with a format spec for a value of a kind ("str", "float", or an int's), as CPython would raise it
    (or what Snakehead does not do yet): "" when it is fine."""
    p = Spec(s)
    if p.too_many:
        return "Too many decimal digits in format string"
    if p.rest != "" or p.type > "\x7f":
        return "invalid format specifier"
    if p.type == "n" and p.fraction != "":
        return "cannot specify ',' or '_' with 'n'"
    if p.dot and not p.precision and p.fraction == "":
        return "format specifier missing precision"
    if kind == "str":
        return str_error(p)
    if kind == "float":
        if p.type not in FLOAT_TYPES:
            return f"unknown format code '{p.type}' for a float"
        return "cannot specify ',' or '_' with 'n'" if p.type == "n" and p.group != "" else ""
    return int_error(p)


def str_error(p: Spec) -> str:
    if p.sign != "":
        return "sign not allowed in string format specifier"
    if p.z:
        return "negative zero coercion (z) not allowed in format specifier"
    if p.alt:
        return "alternate form (#) not allowed in string format specifier"
    if p.group != "":
        return "cannot specify ',' or '_' with a string"
    if p.align == "=":
        return "'=' alignment not allowed in string format specifier"
    return "" if p.type == "" or p.type == "s" else f"unknown format code '{p.type}' for a str"


def int_error(p: Spec) -> str:
    t = p.type
    if t not in INT_TYPES and t not in FLOAT_TYPES:
        return f"unknown format code '{t}' for an int"
    if t != "" and t != "n" and t in FLOAT_TYPES:
        return ""  # the int as a float
    if p.z:
        return "negative zero coercion (z) not allowed in integer format specifier"
    if p.precision:
        return "precision not allowed in integer format specifier"
    if t == "c" and (p.sign != "" or p.alt):
        return "sign or alternate form not allowed with integer format specifier 'c'"
    if (t == "c" or t == "n") and p.group != "":
        return "cannot specify ',' or '_' with 'c' or 'n'"
    if t != "" and t in "boxX" and p.group == ",":
        return "cannot specify ',' with 'b', 'o' or 'x'"
    return ""
