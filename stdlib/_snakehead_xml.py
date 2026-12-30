# SPDX-License-Identifier: MIT
"""A scanner of XML 1.0 with namespaces, for xml.etree.ElementTree: what CPython takes from Expat.

It walks the document's UTF-8 bytes, which come in parts, and gives one event at a time: `next()` its kind, the
fields what it is about. The errors, their numbers and their places are Expat's. It reads no external entity, no external
subset and no parameter entity, as Expat does without a handler for them.
"""
from __future__ import annotations

from typing import Any, Final

__all__ = ["XMLError", "XMLScanner", "NEED_MORE", "START", "END", "DATA", "COMMENT", "PI", "START_NS", "END_NS", "SKIPPED", "DOCTYPE",
           "UNDEFINED_ENTITY", "UNKNOWN_ENCODING", "encoded"]

NEED_MORE: Final = 0    # the end of what was fed, or of the document after finish()
START: Final = 1        # name, attrs
END: Final = 2          # name
DATA: Final = 3         # text
COMMENT: Final = 4      # text
PI: Final = 5           # name, text
START_NS: Final = 6     # name (the prefix), text (the URI)
END_NS: Final = 7       # name
SKIPPED: Final = 8      # text: a reference to an entity that is not known, or external
DOCTYPE: Final = 9      # name, text (the system identifier), public

SYNTAX: Final = 2
NO_ELEMENTS: Final = 3
INVALID_TOKEN: Final = 4
UNCLOSED_TOKEN: Final = 5
PARTIAL_CHAR: Final = 6
TAG_MISMATCH: Final = 7
DUPLICATE_ATTRIBUTE: Final = 8
JUNK: Final = 9
ILLEGAL_PARAMETER_ENTITY: Final = 10
UNDEFINED_ENTITY: Final = 11
RECURSIVE_ENTITY: Final = 12
ASYNC_ENTITY: Final = 13
BAD_CHAR_REF: Final = 14
EXTERNAL_IN_ATTRIBUTE: Final = 16
MISPLACED_DECLARATION: Final = 17
UNKNOWN_ENCODING: Final = 18
INCORRECT_ENCODING: Final = 19
UNCLOSED_CDATA: Final = 20
UNBOUND_PREFIX: Final = 27
UNDECLARING_PREFIX: Final = 28
XML_DECLARATION: Final = 30
PUBLIC_ID: Final = 32
FINISHED: Final = 36
RESERVED_XML: Final = 38
RESERVED_XMLNS: Final = 39
RESERVED_URI: Final = 40
AMPLIFICATION: Final = 43

_MESSAGES: Final[dict[int, str]] = {
    SYNTAX: "syntax error",
    NO_ELEMENTS: "no element found",
    INVALID_TOKEN: "not well-formed (invalid token)",
    UNCLOSED_TOKEN: "unclosed token",
    PARTIAL_CHAR: "partial character",
    TAG_MISMATCH: "mismatched tag",
    DUPLICATE_ATTRIBUTE: "duplicate attribute",
    JUNK: "junk after document element",
    ILLEGAL_PARAMETER_ENTITY: "illegal parameter entity reference",
    UNDEFINED_ENTITY: "undefined entity",
    RECURSIVE_ENTITY: "recursive entity reference",
    ASYNC_ENTITY: "asynchronous entity",
    BAD_CHAR_REF: "reference to invalid character number",
    EXTERNAL_IN_ATTRIBUTE: "reference to external entity in attribute",
    MISPLACED_DECLARATION: "XML or text declaration not at start of entity",
    UNKNOWN_ENCODING: "unknown encoding",
    INCORRECT_ENCODING: "encoding specified in XML declaration is incorrect",
    UNCLOSED_CDATA: "unclosed CDATA section",
    UNBOUND_PREFIX: "unbound prefix",
    UNDECLARING_PREFIX: "must not undeclare prefix",
    XML_DECLARATION: "XML declaration not well-formed",
    PUBLIC_ID: "illegal character(s) in public id",
    FINISHED: "parsing finished",
    RESERVED_XML: "reserved prefix (xml) must not be undeclared or bound to another namespace name",
    RESERVED_XMLNS: "reserved prefix (xmlns) must not be declared or undeclared",
    RESERVED_URI: "prefix must not be bound to one of the reserved namespace names",
    AMPLIFICATION: "limit on input amplification factor (from DTD and entities) breached",
}

XML_URI: Final = "http://www.w3.org/XML/1998/namespace"
XMLNS_URI: Final = "http://www.w3.org/2000/xmlns/"

# What entities may grow to: a hundred times the document, once that is more than 8 MiB (Expat's)
_FACTOR: Final = 100
_THRESHOLD: Final = 8 * 1024 * 1024


class XMLError(Exception):
    """The document is not well-formed: Expat's error `code`, at a line (from 1) and a column (from 0)."""

    def __init__(self, code: int, line: int, column: int) -> None:
        super().__init__(f"{_MESSAGES[code]}: line {line}, column {column}")
        self.code = code
        self.line = line
        self.column = column


class _Wrong(Exception):
    """An error at a place of the text that is read now."""

    def __init__(self, code: int, at: int) -> None:
        super().__init__()
        self.code = code
        self.at = at


class _Cut(Exception):
    """The text ends within a token."""


# What a byte may be in a name: 1 where it may start one, 2 where it may stand further on, 0 not at all. What is no
# ASCII is asked by its character (_name_char).
def _classes() -> list[int]:
    out = [0] * 256
    for c in range(128):
        if chr(c).isalpha() or c == 95 or c == 58:
            out[c] = 1
        elif 48 <= c <= 57 or c == 45 or c == 46:
            out[c] = 2
    for c in range(128, 256):
        out[c] = 3
    return out


_CLASS: Final = _classes()


def _starts_name(c: int) -> bool:
    return (0xC0 <= c <= 0x2FF and c != 0xD7 and c != 0xF7) or (0x370 <= c <= 0x1FFF and c != 0x37E) or 0x200C <= c <= 0x200D \
        or 0x2070 <= c <= 0x218F or 0x2C00 <= c <= 0x2FEF or 0x3001 <= c <= 0xD7FF or 0xF900 <= c <= 0xFDCF or 0xFDF0 <= c <= 0xFFFD


def _continues_name(c: int) -> bool:
    return _starts_name(c) or c == 0xB7 or 0x300 <= c <= 0x36F or 0x203F <= c <= 0x2040


class _Entity:
    def __init__(self, text: bytes, external: bool) -> None:
        self.text = text
        self.external = external
        self.open = False


class _Attribute:
    """What <!ATTLIST> says of an attribute."""

    def __init__(self, name: str, tokens: bool, default: str | None) -> None:
        self.name = name
        self.tokens = tokens   # (a type but CDATA: the spaces of its values are one between two tokens)
        self.default = default


class _Element:
    """An element under way."""

    def __init__(self, raw: bytes, name: str, prefixes: list[str], before: list[str | None]) -> None:
        self.raw = raw
        self.name = name
        self.prefixes = prefixes   # those it binds, and what each stood for
        self.before = before


class _Source:
    """A text that waits for the end of an entity in it."""

    def __init__(self, data: bytes, pos: int, depth: int, entity: _Entity) -> None:
        self.data = data
        self.pos = pos
        self.depth = depth
        self.entity = entity


# (what most elements have; never changed)
_NO_NAMES: list[str] = []
_NO_OLD: list[str | None] = []
_NO_ATTRS: dict[str, Any] = {}


class XMLScanner:
    def __init__(self, encoding: str | None) -> None:
        self.kind = NEED_MORE
        self.name = ""
        self.text = ""
        self.public: str | None = None
        self.attrs: dict[str, Any] = {}
        self.lends = False        # attrs of an element without any is one that nobody changes
        self._encoding = encoding
        self._codec = ""          # (once it is known)
        self._codec_error = 0     # what is wrong with the one that the declaration names
        self.wanted = ""          # (and its name)
        self._raw = b""           # what is not decoded yet
        self._held = False        # a \r at the end of what is
        self._data = b""
        self._pos = 0
        self._line = 1            # the place where _data starts
        self._column = 0
        self._fed = 0
        self._made = 0            # the bytes that entities gave
        self._final = False
        self._begun = False       # something was read
        self._root = False        # the document's element was met
        self._doctype = False
        self._subset = False      # within [ ] of a doctype
        self._external = False    # the document refers to declarations that are not read
        self._open: list[_Element] = []
        self._sources: list[_Source] = []
        self._outer = 0           # the place of the outermost entity's reference
        self._cdata = False
        self._queue: list[tuple[int, str, str]] = []
        self._queued = 0
        self._start_attrs: dict[str, Any] = {}
        self._bound: dict[str, str] = {"xml": XML_URI}
        self._names: dict[bytes, str] = {}
        self._entities: dict[str, _Entity] = {}
        self._attributes: dict[str, list[_Attribute]] = {}
        self._declaring = False   # in a declaration of the document's type, and in a literal of it that began there
        self._literal_at = -1
        self._failed: XMLError | None = None

    # -- what is fed --

    def feed(self, data: bytes) -> None:
        if self._final:
            raise self._error(FINISHED, len(self._data))
        self._raw = self._raw + data if self._raw else data
        self._take()

    def feed_text(self, data: str) -> None:
        if not self._codec:
            self._codec = "utf-8"
            self._encoding = "utf-8"
        self.feed(data.encode("utf-8"))

    def finish(self) -> None:
        self._final = True
        self._take()

    def fail(self, code: int) -> XMLError:
        """The error of that number where the last event began."""
        return self._error(code, self._outer if self._sources else self._at)

    def place(self) -> tuple[int, int]:
        """The line and the column where the last event began."""
        return self._place(self._outer if self._sources else self._at)

    def _take(self) -> None:
        """Decodes what it can of the bytes that were fed."""
        raw = self._raw
        if not self._codec:
            if not self._find_codec(raw):
                return
            raw = self._raw
        self._fed += len(raw)
        if self._codec == "utf-8":
            n = len(raw)
            # (a character that is cut)
            back = 0
            while back < 3 and back < n and raw[n - 1 - back] & 0xC0 == 0x80:
                back += 1
            if back < n:
                c = raw[n - 1 - back]
                size = 4 if c >= 0xF0 else 3 if c >= 0xE0 else 2 if c >= 0xC0 else 1
                n = n - 1 - back if size > back + 1 else n
            part = raw if n == len(raw) else raw[:n]
            self._raw = raw[n:] if n < len(raw) else b""
            try:
                part.decode("utf-8")
            except UnicodeDecodeError as e:
                part = part[:e.start] + b"\xff"   # (an invalid token there)
        elif self._codec.startswith("utf-16"):
            n = len(raw) & ~1
            if n >= 2:
                high = raw[n - 1] if self._codec == "utf-16-le" else raw[n - 2]
                if 0xD8 <= high <= 0xDB:
                    n -= 2
            self._raw = raw[n:]
            part = _from_utf16(raw[:n], self._codec == "utf-16-le")
        else:
            self._raw = b""
            try:
                part = raw.decode(self._codec).encode("utf-8")
            except UnicodeDecodeError as e:
                part = raw[:e.start].decode(self._codec).encode("utf-8") + b"\xff"
        self._add(part)

    def _add(self, part: bytes) -> None:
        """More of the document's text; its line ends are one character each."""
        if self._sources:
            before = self._sources[0].data
            at = self._sources[0].pos
        else:
            before = self._data
            at = self._pos
        if self._held:
            part = b"\r" + part
            self._held = False
        if b"\r" in part:
            # (of a \r at the end it is not known yet whether a \n follows)
            if part.endswith(b"\r") and not self._final:
                part = part[:-1]
                self._held = True
            part = part.replace(b"\r\n", b"\n").replace(b"\r", b"\n")
        if at < len(before):
            part = before[at:] + part
        self._moved(before, at)
        if self._sources:
            self._sources[0].data = part
            self._sources[0].pos = 0
            self._outer = 0
        else:
            self._data = part
            self._pos = 0
        self._at = 0

    def _moved(self, data: bytes, at: int) -> None:
        lines = data.count(b"\n", 0, at)
        if lines:
            self._line += lines
            self._column = 0
            data = data[_line_start(data, at):at]
        else:
            data = data[:at]
        self._column += _characters(data)

    def _find_codec(self, raw: bytes) -> bool:
        """Finds the document's encoding: whether enough of it is there."""
        given = self._encoding
        if len(raw) < 4 and not self._final:
            return False
        if given is not None:
            name = _codec_of(given)
            if name == "utf-16":
                name = "utf-16-le" if raw.startswith(b"\xff\xfe") else "utf-16-be"
            mark = raw[:2]
            if mark in (b"\xff\xfe", b"\xfe\xff") and name.startswith("utf-16"):
                self._raw = raw[2:]
            elif raw.startswith(b"\xef\xbb\xbf") and name == "utf-8":
                self._raw = raw[3:]
            if not name:
                self.wanted = given
                raise self._error(UNKNOWN_ENCODING, 0)
            self._codec = name
            return True
        if raw.startswith(b"\xff\xfe"):
            self._codec = "utf-16-le"
            self._raw = raw[2:]
        elif raw.startswith(b"\xfe\xff"):
            self._codec = "utf-16-be"
            self._raw = raw[2:]
        elif raw.startswith(b"<\x00"):
            self._codec = "utf-16-le"
        elif raw.startswith(b"\x00<"):
            self._codec = "utf-16-be"
        elif raw.startswith(b"\xef\xbb\xbf"):
            self._codec = "utf-8"
            self._raw = raw[3:]
        elif b"<?xml ".startswith(raw[:6]) and not self._final:
            return False
        elif raw.startswith(b"<?xml") and raw[5] in b" \t\n\r":
            end = raw.find(b"?>")
            if end < 0:
                if not self._final:
                    return False
                self._codec = "utf-8"
                return True
            head = raw[:end]
            self._codec = "utf-8"
            at = head.find(b"encoding")
            if at >= 0 and (b"\x00" not in head):
                quote = at + 8
                while quote < end and head[quote] not in b"\"'":
                    quote += 1
                close = head.find(head[quote:quote + 1], quote + 1) if quote < end else -1
                if close > 0:
                    name = head[quote + 1:close].decode("latin-1")
                    found = _codec_of(name)
                    if found.startswith("utf-16"):
                        self._codec_error = INCORRECT_ENCODING
                    elif not found:
                        self._codec_error = UNKNOWN_ENCODING
                        self.wanted = name
                    else:
                        self._codec = found
        else:
            self._codec = "utf-8"
        return True

    # -- places --

    _at = 0   # where the event under way begins, in the text that is read

    def _place(self, at: int) -> tuple[int, int]:
        data = self._sources[0].data if self._sources else self._data
        if not self._codec or (not data and self._raw):
            data = self._raw
        lines = data.count(b"\n", 0, at)
        if lines:
            return self._line + lines, _characters(data[_line_start(data, at):at])
        return self._line, self._column + _characters(data[:at])

    def _error(self, code: int, at: int) -> XMLError:
        line, column = self._place(at)
        self._failed = XMLError(code, line, column)
        return self._failed

    # -- events --

    def next(self) -> int:
        """The next event's kind; NEED_MORE where there is none yet."""
        if self._queued < len(self._queue):
            kind, self.name, self.text = self._queue[self._queued]
            self._queued += 1
            if kind == START:
                self.attrs = self._start_attrs
            self.kind = kind
            return kind
        if self._queue:
            self._queue.clear()
            self._queued = 0
        if self._failed is not None:
            raise self._failed
        self.kind = NEED_MORE
        begun = self._pos
        try:
            while self.kind == NEED_MORE:
                self._at = self._pos
                self._declaring = False
                self._literal_at = -1
                if self._pos >= len(self._data):
                    if self._sources:
                        self._leave()
                        continue
                    if self._final:
                        self._end()
                    return NEED_MORE
                if self._cdata:
                    self._cdata_text()
                elif self._subset:
                    self._declaration()
                elif self._open or self._sources:
                    self._content()
                else:
                    self._outside()
                self._begun = True
        except _Wrong as e:
            raise self._error(e.code, self._outer if self._sources else e.at) from None
        except _Cut:
            self._pos = self._at
            if self._sources:
                raise self._error(UNCLOSED_TOKEN if not self._cdata else UNCLOSED_CDATA, self._outer) from None
            if self._final:
                if self._raw:
                    raise self._error(PARTIAL_CHAR, self._at) from None
                if self._declaring:
                    # (Expat reads a declaration a token at a time)
                    if self._literal_at >= 0:
                        raise self._error(UNCLOSED_TOKEN, self._literal_at) from None
                    raise self._error(NO_ELEMENTS, len(self._data)) from None
                raise self._error(UNCLOSED_CDATA if self._cdata else UNCLOSED_TOKEN, self._at) from None
            return NEED_MORE
        return self.kind

    def _end(self) -> None:
        at = len(self._data)
        if self._raw:
            raise _Wrong(PARTIAL_CHAR, at)
        if self._cdata:
            raise _Wrong(UNCLOSED_CDATA, at)
        if self._open or self._subset or not self._root:
            raise _Wrong(NO_ELEMENTS, at)

    def _leave(self) -> None:
        """The end of an entity's text."""
        source = self._sources[-1]
        if len(self._open) != source.depth or self._cdata:
            raise _Wrong(ASYNC_ENTITY, 0)
        self._sources.pop()
        source.entity.open = False
        self._data = source.data
        self._pos = source.pos
        self._at = source.pos

    # Before the document's element and after it
    def _outside(self) -> None:
        pos = self._space(self._pos)
        data = self._data
        size = len(data)
        self._at = pos
        self._pos = pos
        if pos >= size:
            self._begun = True
            return
        c = data[pos]
        if c != 60:
            raise self._stray(pos)
        if pos + 1 >= size:
            raise _Cut
        c = data[pos + 1]
        if c == 63:
            self._instruction(not self._begun and pos == 0)
        elif c == 33:
            if pos + 2 >= size:
                raise _Cut
            if data[pos + 2] == 45:
                self._comment()
            elif self._root or self._doctype:
                if data[pos + 2] == 91:
                    raise _Wrong(JUNK if self._root else SYNTAX, pos)
                self._letter(pos + 2)
                raise _Wrong(JUNK if self._root else SYNTAX, pos)
            else:
                self._document_type()
        elif self._root:
            if c != 47:
                self._name_at(pos + 1)
            raise _Wrong(JUNK, pos)
        elif c == 47:
            raise _Wrong(INVALID_TOKEN, pos + 1)
        else:
            self._start()

    def _letter(self, pos: int) -> None:
        c = self._data[pos]
        if not (65 <= c <= 90 or 97 <= c <= 122):
            raise _Wrong(INVALID_TOKEN, pos)

    def _content(self) -> None:
        data = self._data
        pos = self._pos
        size = len(data)
        c = data[pos]
        if c == 60:
            if pos + 1 >= size:
                raise _Cut
            c = data[pos + 1]
            if c == 47:
                self._end_tag()
            elif c == 33:
                if pos + 2 >= size:
                    raise _Cut
                if data[pos + 2] == 45:
                    self._comment()
                elif data[pos + 2] == 91:
                    self._keyword(b"CDATA[", pos + 3)
                    self._pos = pos + 9
                    self._cdata = True
                else:
                    raise _Wrong(INVALID_TOKEN, pos + 2)
            elif c == 63:
                self._instruction(False)
            else:
                self._start()
            return
        if c == 38:
            self._reference()
            return
        # text, up to the next markup
        end = data.find(b"<", pos)
        if end < 0:
            end = size
        reference = data.find(b"&", pos, end)
        if reference >= 0:
            end = reference
        close = data.find(b"]]>", pos, end)
        if close >= 0:
            self._valid(pos, close)
            raise _Wrong(INVALID_TOKEN, close + 2)   # (as Expat, at the >)
        if end == size and not self._final and not self._sources:
            while end > pos and data[end - 1] == 93:
                end -= 1
            if end == pos:
                raise _Cut
        self._valid(pos, end)
        self.text = data[pos:end].decode("utf-8")
        self.kind = DATA
        self._pos = end

    def _cdata_text(self) -> None:
        data = self._data
        pos = self._pos
        end = data.find(b"]]>", pos)
        if end >= 0:
            self._valid(pos, end)
            self._cdata = False
            self._pos = end + 3
        else:
            end = len(data)
            while end > pos and data[end - 1] == 93:
                end -= 1
            if end == pos:
                raise _Cut
            self._valid(pos, end)
            self._pos = end
        if end > pos:
            self.text = data[pos:end].decode("utf-8")
            self.kind = DATA

    # A reference in content
    def _reference(self) -> None:
        pos = self._pos
        data = self._data
        end = self._reference_end(pos)
        self._pos = end + 1
        if data[pos + 1] == 35:
            self.text = chr(self._char_of(pos, end))
            self.kind = DATA
            return
        name = data[pos + 1:end].decode("utf-8")
        known = _predefined(name)
        if known:
            self.text = known
            self.kind = DATA
            return
        entity = self._entities.get(name)
        if entity is None and not self._external:
            raise _Wrong(UNDEFINED_ENTITY, pos)
        if entity is None or entity.external:
            self.text = "&" + name + ";"
            self.kind = SKIPPED
            return
        if entity.open:
            raise _Wrong(RECURSIVE_ENTITY, pos)
        self._grow(len(entity.text), pos)
        if not self._sources:
            self._outer = pos
        entity.open = True
        self._sources.append(_Source(data, end + 1, len(self._open), entity))
        self._data = entity.text
        self._pos = 0
        self._at = 0

    def _grow(self, by: int, pos: int) -> None:
        self._made += by
        if self._made > _THRESHOLD and self._made > _FACTOR * self._fed:
            raise _Wrong(AMPLIFICATION, pos)

    def _reference_end(self, pos: int) -> int:
        """The place of the `;` of the reference at pos, whose form is right."""
        data = self._data
        size = len(data)
        at = pos + 1
        if at >= size:
            raise _Cut
        if data[at] != 35:
            at = self._name_at(at)
            colon = data.find(b":", pos, at)
            if colon >= 0:
                raise _Wrong(INVALID_TOKEN, colon)
            if at >= size:
                raise _Cut
            if data[at] != 59:
                raise _Wrong(INVALID_TOKEN, at)
            return at
        at += 1
        if at >= size:
            raise _Cut
        hexadecimal = data[at] == 120
        if hexadecimal:
            at += 1
        first = at
        while at < size:
            c = data[at]
            if not (48 <= c <= 57 or hexadecimal and (65 <= c <= 70 or 97 <= c <= 102)):
                if c != 59 or at == first:
                    raise _Wrong(INVALID_TOKEN, at)
                return at
            at += 1
        raise _Cut

    def _char_of(self, pos: int, end: int) -> int:
        """The character of the reference &#...; from pos to end."""
        digits = self._data[pos + 2:end]
        base = 10
        if digits.startswith(b"x"):
            digits = digits[1:]
            base = 16
        n = 0
        for c in digits:
            n = n * base + (c - 48 if c <= 57 else (c | 32) - 87)
            if n > 0x10FFFF:
                raise _Wrong(BAD_CHAR_REF, pos)
        if n < 32 and n not in (9, 10, 13) or 0xD800 <= n <= 0xDFFF or 0xFFFE <= n <= 0xFFFF:
            raise _Wrong(BAD_CHAR_REF, pos)
        return n

    # -- tags --

    def _start(self) -> None:
        data = self._data
        size = len(data)
        pos = self._pos + 1
        end = self._name_at(pos, True)
        raw = data[pos:end]
        if not self._attributes and self._start_plain(data, raw, end):
            return
        # the attributes: each one's name and where its value is
        names: list[bytes] = []
        places: list[int] = []
        empty = False
        while True:
            at = self._space(end)
            if at >= size:
                raise _Cut
            c = data[at]
            if c == 62:
                end = at + 1
                break
            if c == 47:
                if at + 1 >= size:
                    raise _Cut
                if data[at + 1] != 62:
                    raise _Wrong(INVALID_TOKEN, at + 1)
                empty = True
                end = at + 2
                break
            if at == end:
                raise _Wrong(INVALID_TOKEN, at)
            end = self._name_at(at, True)
            names.append(data[at:end])
            places.append(at)
            end = self._space(end)
            if end >= size:
                raise _Cut
            if data[end] != 61:
                raise _Wrong(INVALID_TOKEN, end)
            end = self._space(end + 1)
            if end >= size:
                raise _Cut
            quote = data[end]
            if quote != 34 and quote != 39:
                raise _Wrong(INVALID_TOKEN, end)
            close = self._value_end(end + 1, quote)
            places.append(end + 1)
            places.append(close)
            end = close + 1
            if end >= size:
                raise _Cut
            c = data[end]
            if c != 32 and c != 10 and c != 9 and c != 47 and c != 62:
                raise _Wrong(INVALID_TOKEN, end)
        name = self._decoded(raw)
        declared = self._attributes.get(name) if self._attributes else None
        self._root = True
        attrs: dict[str, Any] = {}
        prefixes: list[str] = []
        before: list[str | None] = []
        if names or declared is not None:
            given: list[str] = []
            values: list[str] = []
            for i in range(len(names)):
                key = self._decoded(names[i])
                if key in given:
                    raise _Wrong(DUPLICATE_ATTRIBUTE, places[3 * i])
                a = places[3 * i + 1]
                b = places[3 * i + 2]
                value = self._value(data, a, b)
                if declared is not None:
                    for d in declared:
                        if d.name == key and d.tokens:
                            value = " ".join([x for x in value.split(" ") if x])
                given.append(key)
                values.append(value)
            if declared is not None:
                for d in declared:
                    if d.default is not None and d.name not in given:
                        given.append(d.name)
                        values.append(d.default)
            plain = True
            for i in range(len(given)):
                key = given[i]
                if key.startswith("xmlns") and (len(key) == 5 or key[5] == ":"):
                    plain = False
                    prefix = key[6:]
                    self._bind(prefix, values[i], len(key) > 5)
                    prefixes.append(prefix)
                    before.append(self._bound.get(prefix))
                    self._bound[prefix] = values[i]
                    self._queue.append((START_NS, prefix, values[i]))
                elif ":" in key:
                    plain = False
            if plain:
                for i in range(len(given)):
                    attrs[given[i]] = values[i]
            else:
                for i in range(len(given)):
                    key = given[i]
                    if key.startswith("xmlns") and (len(key) == 5 or key[5] == ":"):
                        continue
                    if ":" in key:
                        key = self._expanded(key)
                        if key in attrs:
                            raise _Wrong(DUPLICATE_ATTRIBUTE, places[3 * i] if i < len(names) else self._at)
                    attrs[key] = values[i]
        if ":" in name or self._bound.get(""):
            name = self._expanded(name) if ":" in name else "{" + self._bound[""] + "}" + name
        self._pos = end
        if not empty:
            self._open.append(_Element(raw, name, prefixes, before))
        if prefixes or empty:
            self._queue.append((START, name, ""))
            self._start_attrs = attrs
            if empty:
                self._queue.append((END, name, ""))
                self._unbind(prefixes, before)
            self.kind, self.name, self.text = self._queue[0]
            self._queued = 1
            if self.kind == START:
                self.attrs = attrs
            return
        self.name = name
        self.attrs = attrs
        self.kind = START

    def _start_plain(self, data: bytes, raw: bytes, end: int) -> bool:
        """A start tag that is not an end tag too, of a name and attributes without a namespace: False, and nothing done, where
        it is any other, or wrong"""
        name = self._decoded(raw)
        if ":" in name or "" in self._bound:
            return False
        attrs = _NO_ATTRS
        size = len(data)
        while data[end] != 62:
            if data[end] != 32 or end + 1 >= size or _CLASS[data[end + 1]] == 0:
                return False
            at = end + 1
            end = self._name_at(at, True)
            if data[end] != 61 or end + 2 >= size:
                return False
            quote = data[end + 1]
            if quote != 34 and quote != 39:
                return False
            key = self._decoded(data[at:end])
            at = end + 2
            close = self._value_end(at, quote)
            end = close + 1
            if end >= size or ":" in key or key.startswith("xmlns") or key in attrs or data.find(b"&", at, close) >= 0:
                return False
            if attrs is _NO_ATTRS:
                attrs = {}
            attrs[key] = self._value(data, at, close)
        self._root = True
        self._pos = end + 1
        self._open.append(_Element(raw, name, _NO_NAMES, _NO_OLD))
        self.name = name
        self.attrs = attrs if self.lends or attrs is not _NO_ATTRS else {}
        self.kind = START
        return True

    def _bind(self, prefix: str, uri: str, named: bool) -> None:
        if named and not uri:
            raise _Wrong(UNDECLARING_PREFIX, self._at)
        if prefix == "xmlns":
            raise _Wrong(RESERVED_XMLNS, self._at)
        if (prefix == "xml") != (uri == XML_URI):
            raise _Wrong(RESERVED_XML if prefix == "xml" else RESERVED_URI, self._at)
        if uri == XMLNS_URI:
            raise _Wrong(RESERVED_URI, self._at)
        if "}" in uri:   # (Expat's, whose names have it between the URI and the rest)
            raise _Wrong(SYNTAX, self._at)

    def _unbind(self, prefixes: list[str], before: list[str | None]) -> None:
        for i in range(len(prefixes) - 1, -1, -1):
            old = before[i]
            if old is None:
                del self._bound[prefixes[i]]
            else:
                self._bound[prefixes[i]] = old
            self._queue.append((END_NS, prefixes[i], ""))

    def _expanded(self, name: str) -> str:
        """prefix:local as {uri}local"""
        prefix, _, local = name.partition(":")
        uri = self._bound.get(prefix)
        if uri is None:
            raise _Wrong(UNBOUND_PREFIX, self._at)
        return "{" + uri + "}" + local

    def _end_tag(self) -> None:
        data = self._data
        pos = self._pos + 2
        size = len(data)
        depth = self._sources[-1].depth if self._sources else 0
        if len(self._open) > depth:
            # (nearly always the name that is looked for, and nothing after it)
            element = self._open[-1]
            end = pos + len(element.raw)
            if end < size and data[end] == 62 and data.startswith(element.raw, pos):
                self._close(element, end + 1)
                return
        end = self._name_at(pos)
        at = self._space(end)
        if at >= size:
            raise _Cut
        if data[at] != 62:
            raise _Wrong(INVALID_TOKEN, at)
        if len(self._open) == depth:
            raise _Wrong(ASYNC_ENTITY, self._pos)
        element = self._open[-1]
        if data[pos:end] != element.raw:
            raise _Wrong(TAG_MISMATCH, pos)
        self._close(element, at + 1)

    def _close(self, element: _Element, end: int) -> None:
        self._open.pop()
        self._pos = end
        self.kind = END
        self.name = element.name
        if element.prefixes:
            self._unbind(element.prefixes, element.before)

    # -- the parts of a tag --

    def _space(self, pos: int) -> int:
        data = self._data
        size = len(data)
        while pos < size:
            c = data[pos]
            if c != 32 and c != 10 and c != 9:
                break
            pos += 1
        return pos

    def _decoded(self, raw: bytes) -> str:
        found = self._names.get(raw)
        if found is None:
            found = raw.decode("utf-8")
            self._names[raw] = found
        return found

    def _name_at(self, pos: int, qualified: bool = False) -> int:
        """The place after the name at pos; in a qualified one a colon stands between two parts."""
        data = self._data
        size = len(data)
        classes = _CLASS
        at = pos
        first = True
        colon = False
        while at < size:
            c = data[at]
            k = classes[c]
            if k == 0:
                break
            if k == 3:
                n = 4 if c >= 0xF0 else 3 if c >= 0xE0 else 2
                if c == 0xFF:
                    raise _Wrong(INVALID_TOKEN, at)
                if at + n > size:
                    raise _Cut
                char = ord(data[at:at + n].decode("utf-8"))
                if not (_starts_name(char) if first else _continues_name(char)):
                    raise _Wrong(INVALID_TOKEN, at)
                at += n
                first = False
                continue
            if c == 58 and qualified:
                if first or colon:
                    raise _Wrong(INVALID_TOKEN, at)
                colon = True
                first = True
                at += 1
                continue
            if first and k == 2:
                raise self._stray(at) if self._declaring else _Wrong(INVALID_TOKEN, at)
            first = False
            at += 1
        if at >= size:
            raise _Cut
        if first:
            raise self._stray(at) if self._declaring else _Wrong(INVALID_TOKEN, at)
        return at

    def _value_end(self, pos: int, quote: int) -> int:
        """The quote that ends the attribute's value from pos on."""
        data = self._data
        end = data.find(b'"' if quote == 34 else b"'", pos)
        stop = end if end >= 0 else len(data)
        less = data.find(b"<", pos, stop)
        if less >= 0:
            stop = less
        at = data.find(b"&", pos, stop)
        while at >= 0:
            self._valid(pos, at)
            pos = self._reference_end(at)
            at = data.find(b"&", pos, stop)
        self._valid(pos, stop)
        if less >= 0:
            raise _Wrong(INVALID_TOKEN, less)
        if end < 0:
            raise _Cut
        return end

    def _value(self, data: bytes, pos: int, end: int) -> str:
        """An attribute's value: its references are replaced and its white space is spaces."""
        if data.find(b"&", pos, end) < 0:
            raw = data[pos:end]
            if b"\n" in raw or b"\t" in raw:
                raw = raw.replace(b"\n", b" ").replace(b"\t", b" ")
            return raw.decode("utf-8")
        out: list[str] = []
        self._put_value(data, pos, end, out, self._at, False)
        return "".join(out)

    def _put_value(self, data: bytes, pos: int, end: int, out: list[str], place: int, nested: bool) -> None:
        while pos < end:
            at = data.find(b"&", pos, end)
            if at < 0:
                at = end
            if at > pos:
                out.append(data[pos:at].decode("utf-8").replace("\n", " ").replace("\t", " ").replace("\r", " "))
            if at == end:
                return
            stop = data.find(b";", at)
            if data[at + 1] == 35:
                saved = self._data
                self._data = data
                try:
                    n = self._char_of(at, stop)
                except _Wrong as e:
                    raise _Wrong(e.code, place if nested else at) from None
                finally:
                    self._data = saved
                out.append(chr(n))
            else:
                name = data[at + 1:stop].decode("utf-8")
                known = _predefined(name)
                if known:
                    out.append(known)
                else:
                    entity = self._entities.get(name)
                    if entity is None:
                        if not self._external:
                            raise _Wrong(UNDEFINED_ENTITY, place)
                    elif entity.open:
                        raise _Wrong(RECURSIVE_ENTITY, place)
                    elif entity.external:
                        raise _Wrong(EXTERNAL_IN_ATTRIBUTE, place)
                    else:
                        if b"<" in entity.text:
                            raise _Wrong(INVALID_TOKEN, place)
                        self._grow(len(entity.text), place)
                        self._check_references(entity.text, place)
                        entity.open = True
                        self._put_value(entity.text, 0, len(entity.text), out, place, True)
                        entity.open = False
            pos = stop + 1

    def _check_references(self, text: bytes, place: int) -> None:
        saved = self._data
        self._data = text
        try:
            at = text.find(b"&")
            while at >= 0:
                at = text.find(b"&", self._reference_end(at))
        except (_Wrong, _Cut):
            raise _Wrong(INVALID_TOKEN, place) from None
        finally:
            self._data = saved

    def _valid(self, pos: int, end: int) -> None:
        """Whether XML has the characters from pos to end."""
        data = self._data
        for i in range(pos, end):
            c = data[i]
            if c < 32:
                if c != 10 and c != 9 and c != 13:
                    raise _Wrong(INVALID_TOKEN, i)
            elif c >= 0xEF:
                if c == 0xFF or c == 0xEF and data[i + 1] == 0xBF and data[i + 2] >= 0xBE:
                    raise _Wrong(INVALID_TOKEN, i)

    def _stray(self, pos: int) -> _Wrong:
        """The error of what stands at pos, where the document's type or nothing goes on so: Expat asks first whether it is a token of a
        declaration at all."""
        data = self._data
        size = len(data)
        code = JUNK if self._root else SYNTAX
        c = data[pos]
        if c == 34 or c == 39:
            end = data.find(data[pos:pos + 1], pos + 1)
            self._valid(pos + 1, end if end >= 0 else size)
            if end < 0:
                return _Wrong(UNCLOSED_TOKEN, pos)
            if end + 1 < size and data[end + 1] not in b" \t\n\r>%[":
                return _Wrong(INVALID_TOKEN, end + 1)
            return _Wrong(code, pos)
        if c in b"[](),|>":
            return _Wrong(code, pos)
        at = pos
        if c == 35 or c == 37:
            at += 1
            if at >= size:
                return _Wrong(UNCLOSED_TOKEN if c == 35 else code, pos)
            if c == 37 and data[at] in b" \t\n\r%":
                return _Wrong(code, pos)
            if not _CLASS[data[at]] & 1:
                return _Wrong(INVALID_TOKEN, at)
        first = at
        while at < size:
            c = data[at]
            k = _CLASS[c]
            if k == 3:
                n = 4 if c >= 0xF0 else 3 if c >= 0xE0 else 2
                if c == 0xFF or at + n > size or not _continues_name(ord(data[at:at + n].decode("utf-8"))):
                    return _Wrong(INVALID_TOKEN, at)
                at += n
            elif k == 0:
                break
            else:
                at += 1
        if at == first:
            return _Wrong(INVALID_TOKEN, at)
        if at < size:
            c = data[at]
            if data[pos] == 37:
                good = c == 59
            else:
                good = c in b" \t\n\r>),|[%" or c in b"+*?" and _CLASS[data[first]] & 1 == 1
            if not good:
                return _Wrong(INVALID_TOKEN, at)
        return _Wrong(code, pos)

    def _keyword(self, word: bytes, pos: int) -> None:
        data = self._data
        for i in range(len(word)):
            if pos + i >= len(data):
                raise _Cut
            if data[pos + i] != word[i]:
                raise _Wrong(INVALID_TOKEN, pos + i)

    # -- comments and processing instructions --

    def _comment(self) -> None:
        data = self._data
        pos = self._pos + 3
        if pos >= len(data):
            raise _Cut
        if data[pos] != 45:
            raise _Wrong(INVALID_TOKEN, pos)
        pos += 1
        end = data.find(b"--", pos)
        if end < 0:
            self._valid(pos, len(data))
            raise _Cut
        self._valid(pos, end)
        if end + 2 >= len(data):
            raise _Cut
        if data[end + 2] != 62:
            raise _Wrong(INVALID_TOKEN, end + 2)
        self.text = data[pos:end].decode("utf-8")
        self.kind = COMMENT
        self._pos = end + 3

    def _instruction(self, first: bool) -> None:
        data = self._data
        pos = self._pos + 2
        size = len(data)
        after = self._name_at(pos)
        target = self._decoded(data[pos:after])
        if target.lower() == "xml" and target != "xml":
            raise _Wrong(INVALID_TOKEN, after)
        if data[after] == 63:
            if after + 1 >= size:
                raise _Cut
            if data[after + 1] != 62:
                raise _Wrong(INVALID_TOKEN, after + 1)
            end = start = after
        else:
            start = self._space(after)
            if start == after:
                raise _Wrong(INVALID_TOKEN, after)
            end = data.find(b"?>", start)
            if end < 0:
                self._valid(start, size)
                raise _Cut
            self._valid(start, end)
        if target == "xml":
            if not first:
                raise _Wrong(MISPLACED_DECLARATION, self._pos)
            self._declared(after, end)
            self._pos = end + 2
            return
        if ":" in target:
            raise _Wrong(INVALID_TOKEN, pos + data[pos:after].find(b":"))
        self.name = target
        self.text = data[start:end].decode("utf-8")
        self.kind = PI
        self._pos = end + 2

    def _declared(self, pos: int, end: int) -> None:
        """<?xml version="1.0" encoding="..." standalone="..."?>"""
        data = self._data
        step = 0
        named = 0
        while True:
            at = pos
            pos = self._space(pos)
            if pos >= end:
                if step == 0:
                    raise _Wrong(XML_DECLARATION, end)
                if self._codec_error:
                    raise _Wrong(self._codec_error, named)
                return
            if pos == at:
                raise _Wrong(XML_DECLARATION, pos)
            begin = pos
            while pos < end and data[pos] != 61 and data[pos] not in b" \t\n\r":
                if data[pos] >= 128:
                    raise _Wrong(XML_DECLARATION, pos)
                pos += 1
            name = data[begin:pos]
            pos = self._space(pos)
            if pos >= end or data[pos] != 61:
                raise _Wrong(XML_DECLARATION, pos)
            pos = self._space(pos + 1)
            if pos >= end or data[pos] != 34 and data[pos] != 39:
                raise _Wrong(XML_DECLARATION, pos)
            close = pos + 1
            while close < end and data[close] != data[pos]:
                c = data[close]
                if not (97 <= c <= 122 or 65 <= c <= 90 or 48 <= c <= 57 or c in b"._-"):
                    raise _Wrong(XML_DECLARATION, close)
                close += 1
            if close >= end:
                raise _Wrong(XML_DECLARATION, end)
            value = data[pos + 1:close]
            wanted = 1 if name == b"version" else 2 if name == b"encoding" else 3 if name == b"standalone" else 0
            if wanted <= step or step == 0 and wanted != 1:
                raise _Wrong(XML_DECLARATION, begin)
            step = wanted
            if wanted == 2 and not (value and _CLASS[value[0]] == 1) or wanted == 3 and value != b"yes" and value != b"no":
                raise _Wrong(XML_DECLARATION, pos + 1)
            if wanted == 2:
                named = pos + 1
            pos = close + 1

    # -- the document's type --

    def _document_type(self) -> None:
        data = self._data
        pos = self._pos
        size = len(data)
        self._letter(pos + 2)
        at = pos + 2
        while at < size and (65 <= data[at] <= 90 or 97 <= data[at] <= 122):
            at += 1
        if at >= size:
            raise _Cut
        c = data[at]
        if c != 32 and c != 10 and c != 9:
            raise _Wrong(INVALID_TOKEN, at)
        if data[pos + 2:at] != b"DOCTYPE":
            raise _Wrong(SYNTAX, pos)
        self._declaring = True
        begin = self._gap(at)
        at = self._name_at(begin)
        name = data[begin:at].decode("utf-8")
        at = self._space(at)
        if at >= size:
            raise _Cut
        public: str | None = None
        system = ""
        external = False
        if data[at] != 91 and data[at] != 62:
            public, system, at = self._external_id(at, False)
            external = True
            at = self._space(at)
            if at >= size:
                raise _Cut
        if data[at] == 91:
            self._subset = True
        elif data[at] != 62:
            raise self._stray(at)
        self._external = self._external or external
        self._doctype = True
        self._pos = at + 1
        self.name = name
        self.public = public
        self.text = system
        if external:
            self.kind = DOCTYPE

    def _gap(self, pos: int) -> int:
        """The place after the white space that has to be at pos."""
        at = self._space(pos)
        if at >= len(self._data):
            raise _Cut
        if at == pos:
            raise _Wrong(INVALID_TOKEN, pos)
        return at

    def _literal(self, pos: int) -> int:
        """The quote that ends the literal whose first one is at pos."""
        data = self._data
        if pos >= len(data):
            raise _Cut
        if data[pos] != 34 and data[pos] != 39:
            raise self._stray(pos)
        self._literal_at = pos
        end = data.find(data[pos:pos + 1], pos + 1)
        self._valid(pos + 1, end if end >= 0 else len(data))
        if end < 0:
            raise _Cut
        self._literal_at = -1
        return end

    def _external_id(self, pos: int, notation: bool) -> tuple[str | None, str, int]:
        data = self._data
        at = self._name_at(pos)
        word = data[pos:at]
        public: str | None = None
        if word == b"PUBLIC":
            pos = self._gap(at)
            end = self._literal(pos)
            for i in range(pos + 1, end):
                c = data[i]
                if not (97 <= c <= 122 or 63 <= c <= 90 or 39 <= c <= 59 or c in b" \n\r!#$%=_"):
                    raise _Wrong(PUBLIC_ID, i)
            public = " ".join(data[pos + 1:end].decode("utf-8").split())
            at = end + 1
            if notation:
                after = self._space(at)
                if after >= len(data):
                    raise _Cut
                if data[after] == 62:
                    return public, "", after
        elif word != b"SYSTEM":
            raise _Wrong(SYNTAX, pos)
        pos = self._gap(at)
        end = self._literal(pos)
        return public, data[pos + 1:end].decode("utf-8"), end + 1

    # One declaration of the internal subset
    def _declaration(self) -> None:
        data = self._data
        size = len(data)
        pos = self._space(self._pos)
        self._pos = pos
        self._at = pos
        if pos >= size:
            return
        c = data[pos]
        if c == 93:
            at = self._space(pos + 1)
            if at >= size:
                raise _Cut
            if data[at] != 62:
                raise self._stray(at)
            self._subset = False
            self._pos = at + 1
            return
        if c == 37:
            end = self._name_at(pos + 1)
            if data[end] != 59:
                raise _Wrong(INVALID_TOKEN, end)
            self._external = True   # (what it stands for is not read)
            self._pos = end + 1
            return
        if c != 60:
            raise self._stray(pos)
        if pos + 2 >= size:
            raise _Cut
        if data[pos + 1] == 63:
            self._instruction(False)
            return
        if data[pos + 1] != 33:
            raise _Wrong(SYNTAX if _CLASS[data[pos + 1]] & 1 else INVALID_TOKEN, pos if _CLASS[data[pos + 1]] & 1 else pos + 1)
        if data[pos + 2] == 45:
            self._comment()
            return
        self._letter(pos + 2)
        at = pos + 2
        while at < size and 65 <= data[at] <= 90:
            at += 1
        if at >= size:
            raise _Cut
        word = data[pos + 2:at]
        c = data[at]
        if c != 32 and c != 10 and c != 9:
            raise _Wrong(INVALID_TOKEN, at)
        self._declaring = True
        if word == b"ENTITY":
            self._pos = self._entity(at)
        elif word == b"ATTLIST":
            self._pos = self._attlist(at)
        elif word == b"ELEMENT" or word == b"NOTATION":
            self._pos = self._other(at, word == b"NOTATION")
        else:
            raise _Wrong(SYNTAX, pos)

    def _entity(self, at: int) -> int:
        data = self._data
        pos = self._gap(at)
        parameter = data[pos] == 37
        if parameter:
            pos = self._gap(pos + 1)
        at = self._name_at(pos)
        name = data[pos:at].decode("utf-8")
        pos = self._gap(at)
        external = False
        text = b""
        if data[pos] == 34 or data[pos] == 39:
            end = self._literal(pos)
            text = self._entity_text(pos + 1, end)
            at = end + 1
        else:
            external = True
            _, _, at = self._external_id(pos, False)
            after = self._space(at)
            if after >= len(data):
                raise _Cut
            if data[after] != 62 and not parameter:
                stop = self._name_at(after)
                if data[after:stop] != b"NDATA":
                    raise _Wrong(SYNTAX, after)
                at = self._name_at(self._gap(stop))
        at = self._close_declaration(at)
        if not parameter and name not in self._entities and not _predefined(name):
            self._entities[name] = _Entity(text, external)
        return at

    def _entity_text(self, pos: int, end: int) -> bytes:
        """An entity's value: the references to characters are replaced, those to entities stay."""
        data = self._data
        percent = data.find(b"%", pos, end)
        if percent >= 0:
            raise _Wrong(ILLEGAL_PARAMETER_ENTITY, percent)
        at = data.find(b"&", pos, end)
        if at < 0:
            return data[pos:end]
        out: list[bytes] = []
        while at >= 0:
            out.append(data[pos:at])
            stop = self._reference_end(at)
            out.append(chr(self._char_of(at, stop)).encode("utf-8") if data[at + 1] == 35 else data[at:stop + 1])
            pos = stop + 1
            at = data.find(b"&", pos, end)
        out.append(data[pos:end])
        return b"".join(out)

    def _close_declaration(self, at: int) -> int:
        at = self._space(at)
        if at >= len(self._data):
            raise _Cut
        if self._data[at] != 62:
            raise self._stray(at)
        return at + 1

    def _attlist(self, at: int) -> int:
        data = self._data
        size = len(data)
        pos = self._gap(at)
        at = self._name_at(pos)
        element = data[pos:at].decode("utf-8")
        found: list[_Attribute] = []
        while True:
            pos = self._space(at)
            if pos >= size:
                raise _Cut
            if data[pos] == 62:
                break
            if pos == at:
                raise _Wrong(INVALID_TOKEN, pos)
            at = self._name_at(pos)
            name = data[pos:at].decode("utf-8")
            pos = self._gap(at)
            tokens = True
            if data[pos] == 40:
                at = self._group(pos)
            else:
                at = self._name_at(pos)
                word = data[pos:at]
                tokens = word != b"CDATA"
                if word == b"NOTATION":
                    at = self._group(self._gap(at))
                elif word not in (b"CDATA", b"ID", b"IDREF", b"IDREFS", b"ENTITY", b"ENTITIES", b"NMTOKEN", b"NMTOKENS"):
                    raise _Wrong(SYNTAX, pos)
            pos = self._gap(at)
            default: str | None = None
            if data[pos] == 35:
                at = self._name_at(pos + 1)
                word = data[pos + 1:at]
                if word == b"FIXED":
                    pos = self._gap(at)
                elif word != b"IMPLIED" and word != b"REQUIRED":
                    raise _Wrong(SYNTAX, pos)
                else:
                    pos = -1
            if pos >= 0:
                self._literal(pos)
                end = self._value_end(pos + 1, data[pos])
                default = self._value(data, pos + 1, end)
                if tokens:
                    default = " ".join([x for x in default.split(" ") if x])
                at = end + 1
            found.append(_Attribute(name, tokens, default))
        known = self._attributes.setdefault(element, [])
        for a in found:
            if not any(a.name == b.name for b in known):
                known.append(a)
        return pos + 1

    def _group(self, pos: int) -> int:
        """The place after the ( ) at pos."""
        data = self._data
        if data[pos] != 40:
            raise _Wrong(SYNTAX, pos)
        end = data.find(b")", pos)
        if end < 0:
            raise _Cut
        for part in data[pos + 1:end].split(b"|"):
            if not part.strip() or len(part.split()) != 1:
                raise _Wrong(SYNTAX, pos)
        return end + 1

    def _other(self, at: int, notation: bool) -> int:
        """<!ELEMENT> and <!NOTATION>, which nothing here asks"""
        data = self._data
        at = self._name_at(self._gap(at))
        pos = self._gap(at)
        if notation:
            _, _, at = self._external_id(pos, True)
            return self._close_declaration(at)
        if data[pos] != 40:
            at = self._name_at(pos)
            if data[pos:at] != b"EMPTY" and data[pos:at] != b"ANY":
                raise _Wrong(SYNTAX, pos)
            return self._close_declaration(at)
        depth = 0
        first = True   # (a name or a group has to come)
        while pos < len(data):
            c = data[pos]
            if c != 32 and c != 10 and c != 9:
                if first and c in b"?*+|,)" or c == 0xFF or c == 0xEF and data[pos + 1] == 0xBF and data[pos + 2] >= 0xBE:
                    raise _Wrong(INVALID_TOKEN, pos)
                first = c in b"(|,"
            if c == 40:
                depth += 1
            elif c == 41:
                depth -= 1
                if depth == 0:
                    pos += 1
                    if pos < len(data) and data[pos] in b"*+?":
                        pos += 1
                    return self._close_declaration(pos)
            elif not (_CLASS[c] or c in b"#|,*+? \n\t"):
                raise _Wrong(INVALID_TOKEN, pos)
            pos += 1
        raise _Cut


def _predefined(name: str) -> str:
    if name == "lt":
        return "<"
    if name == "gt":
        return ">"
    if name == "amp":
        return "&"
    if name == "quot":
        return '"'
    if name == "apos":
        return "'"
    return ""


def encoded(text: str, encoding: str) -> bytes:
    """What a text is in an encoding, with &#...; for a character that it lacks (CPython's xmlcharrefreplace)."""
    low = encoding.lower().replace("_", "-")
    if low == "utf-16" or low == "utf-16le" or low == "utf-16-le" or low == "utf-16be" or low == "utf-16-be":
        units = bytearray(b"\xff\xfe" if low == "utf-16" else b"")
        for char in text:
            c = ord(char)
            pair = [c] if c < 0x10000 else [0xD7C0 + (c >> 10), 0xDC00 + (c & 0x3FF)]
            for unit in pair:
                units.append(unit >> 8 if low.endswith("be") else unit & 0xFF)
                units.append(unit & 0xFF if low.endswith("be") else unit >> 8)
        return bytes(units)
    try:
        return text.encode(encoding)
    except UnicodeEncodeError:
        top = 0x80 if _codec_of(encoding) == "ascii" else 0x100
        return "".join([c if ord(c) < top else f"&#{ord(c)};" for c in text]).encode(encoding)


def _from_utf16(raw: bytes, little: bool) -> bytes:
    """The UTF-8 of UTF-16; a surrogate alone is an invalid token."""
    out: list[str] = []
    i = 0
    while i + 1 < len(raw):
        c = raw[i] | raw[i + 1] << 8 if little else raw[i] << 8 | raw[i + 1]
        i += 2
        if 0xD800 <= c <= 0xDFFF:
            low = 0
            if c <= 0xDBFF and i + 1 < len(raw):
                low = raw[i] | raw[i + 1] << 8 if little else raw[i] << 8 | raw[i + 1]
            if not 0xDC00 <= low <= 0xDFFF:
                return "".join(out).encode("utf-8") + b"\xff"
            i += 2
            c = 0x10000 + ((c - 0xD800) << 10) + (low - 0xDC00)
        out.append(chr(c))
    return "".join(out).encode("utf-8")


def _line_start(data: bytes, at: int) -> int:
    while at > 0 and data[at - 1] != 10:
        at -= 1
    return at


def _characters(data: bytes) -> int:
    n = 0
    for c in data:
        if c & 0xC0 != 0x80:
            n += 1
    return n


def _codec_of(name: str) -> str:
    """The codec of an encoding's name, "" for one that is not known."""
    low = name.lower()
    if low in ("utf-8", "utf8"):
        return "utf-8"
    if low in ("utf-16", "utf-16le", "utf-16be"):
        return "utf-16" if low == "utf-16" else low[:6] + "-" + low[6:]
    if low in ("us-ascii", "ascii"):
        return "ascii"
    if low in ("iso-8859-1", "latin-1", "latin1"):
        return "latin-1"
    try:
        b"a".decode(low)
    except LookupError:
        return ""
    return low
