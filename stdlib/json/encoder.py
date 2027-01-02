# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Implementation of JSONEncoder

Plain values (None, bools, ints, floats, strs, lists and dicts of str keys) are encoded by
json._encode, typed code; the others by CPython's own functions, here.

Adapted from CPython 3.14's Lib/json/encoder.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: dynamic code with typeshed's types on the public
signatures; _make_iterencode's three generators as the methods of a class that write into a list,
which iterencode() then iterates.
"""

from collections.abc import Iterator
from typing import Any

from json._encode import PlainEncoder, float_text
from json._encode import encode_basestring as encode_basestring, encode_basestring_ascii as encode_basestring_ascii

__all__ = ["JSONEncoder"]


class JSONEncoder:
    """Extensible JSON <https://json.org> encoder for Python data structures.

    Supports the following objects and types by default:

    +-------------------+---------------+
    | Python            | JSON          |
    +===================+===============+
    | dict              | object        |
    +-------------------+---------------+
    | list, tuple       | array         |
    +-------------------+---------------+
    | str               | string        |
    +-------------------+---------------+
    | int, float        | number        |
    +-------------------+---------------+
    | True              | true          |
    +-------------------+---------------+
    | False             | false         |
    +-------------------+---------------+
    | None              | null          |
    +-------------------+---------------+

    To extend this to recognize other objects, subclass and implement a
    ``.default()`` method with another method that returns a serializable
    object for ``o`` if possible, otherwise it should call the superclass
    implementation (to raise ``TypeError``).

    """
    def __init__(self, *, skipkeys: bool = False, ensure_ascii: bool = True,
                 check_circular: bool = True, allow_nan: bool = True, sort_keys: bool = False,
                 indent: Any = None, separators: Any = None, default: Any = None) -> None:
        """Constructor for JSONEncoder, with sensible defaults.

        If skipkeys is false, then it is a TypeError to attempt
        encoding of keys that are not str, int, float, bool or None.
        If skipkeys is True, such items are simply skipped.

        If ensure_ascii is true, the output is guaranteed to be str objects
        with all incoming non-ASCII and non-printable characters escaped.
        If ensure_ascii is false, the output can contain non-ASCII and
        non-printable characters.

        If check_circular is true, then lists, dicts, and custom encoded
        objects will be checked for circular references during encoding to
        prevent an infinite recursion (which would cause an RecursionError).
        Otherwise, no such check takes place.

        If allow_nan is true, then NaN, Infinity, and -Infinity will be
        encoded as such.  This behavior is not JSON specification compliant,
        but is consistent with most JavaScript based encoders and decoders.
        Otherwise, it will be a ValueError to encode such floats.

        If sort_keys is true, then the output of dictionaries will be
        sorted by key; this is useful for regression tests to ensure
        that JSON serializations can be compared on a day-to-day basis.

        If indent is a non-negative integer, then JSON array
        elements and object members will be pretty-printed with that
        indent level.  An indent level of 0 will only insert newlines.
        None is the most compact representation.

        If specified, separators should be an (item_separator,
        key_separator) tuple.  The default is (', ', ': ') if *indent* is
        ``None`` and (',', ': ') otherwise.  To get the most compact JSON
        representation, you should specify (',', ':') to eliminate
        whitespace.

        If specified, default is a function that gets called for objects
        that can't otherwise be serialized.  It should return a JSON
        encodable version of the object or raise a ``TypeError``.

        """

        self.skipkeys = skipkeys
        self.ensure_ascii = ensure_ascii
        self.check_circular = check_circular
        self.allow_nan = allow_nan
        self.sort_keys = sort_keys
        self.indent = indent
        self.item_separator = ', '
        self.key_separator = ': '
        if separators is not None:
            item_separator, key_separator = separators
            self.item_separator = item_separator
            self.key_separator = key_separator
        elif indent is not None:
            self.item_separator = ','
        # called in place of the method default() (CPython sets self.default)
        self._snk_default = default

    def default(self, o: Any) -> Any:
        """Implement this method in a subclass such that it returns
        a serializable object for ``o``, or calls the base implementation
        (to raise a ``TypeError``).

        For example, to support arbitrary iterators, you could
        implement default like this::

            def default(self, o):
                try:
                    iterable = iter(o)
                except TypeError:
                    pass
                else:
                    return list(iterable)
                # Let the base class default method raise the TypeError
                return super().default(o)

        """
        raise TypeError(f'Object of type {type(o).__name__} '
                        f'is not JSON serializable')

    def _snk_indent_text(self):
        if self.indent is None or isinstance(self.indent, str):
            return self.indent
        return ' ' * self.indent

    def _snk_plain(self, o):
        """o's text where json._encode can make it, else None."""
        for option in (self.ensure_ascii, self.allow_nan, self.sort_keys):
            if option is not True and option is not False:
                return None
        for option in (self.item_separator, self.key_separator):
            if not isinstance(option, str):
                return None
        return PlainEncoder(self.ensure_ascii, self.allow_nan, self.sort_keys, self._snk_indent_text(),
                            self.item_separator, self.key_separator).encode(o)

    def encode(self, o: Any) -> str:
        """Return a JSON string representation of a Python data structure.

        >>> from json.encoder import JSONEncoder
        >>> JSONEncoder().encode({"foo": ["bar", "baz"]})
        '{"foo": ["bar", "baz"]}'

        """
        text = self._snk_plain(o)
        if text is None:
            text = ''.join(self._snk_chunks(o, True))
        return text

    def iterencode(self, o: Any, _one_shot: bool = False) -> Iterator[str]:
        """Encode the given object and yield each string
        representation as available.

        For example::

            for chunk in JSONEncoder().iterencode(bigobject):
                mysocket.write(chunk)

        Snakehead: the whole object is encoded when the first chunk is taken.
        """
        for chunk in self._snk_chunks(o, False):
            yield chunk

    def _snk_chunks(self, o, whole):
        writer = _Writer(self, whole)
        writer.value(o, 0)
        return writer.out


def _size(x):
    """How many items the list, tuple or dict x holds, whatever its class says"""
    if isinstance(x, dict):
        return dict.__len__(x)
    return list.__len__(x) if isinstance(x, list) else len(x)


class _Writer:
    """_make_iterencode of CPython's: each method writes its chunks into out. whole: for encode(), whose C
    code asks no __len__ or __bool__ of a class below list or dict."""

    def __init__(self, encoder, whole):
        self.whole = whole
        self.encoder = encoder
        self.markers = {} if encoder.check_circular else None
        self.indent = encoder._snk_indent_text()
        self.out = []

    def string(self, s):
        return encode_basestring_ascii(s) if self.encoder.ensure_ascii else encode_basestring(s)

    def floatstr(self, o):
        return float_text(float(o), bool(self.encoder.allow_nan))

    def mark(self, o):
        if self.markers is None:
            return None
        markerid = id(o)
        if markerid in self.markers:
            raise ValueError("Circular reference detected")
        self.markers[markerid] = o
        return markerid

    def unmark(self, markerid):
        if self.markers is not None:
            del self.markers[markerid]

    def array(self, lst, level):
        out = self.out
        if not (_size(lst) if self.whole else lst):
            out.append('[]')
            return
        markerid = self.mark(lst)
        out.append('[')
        separator = self.encoder.item_separator
        if self.indent is not None:
            newline_indent = '\n' + self.indent * (level + 1)
            separator = separator + newline_indent
            out.append(newline_indent)
        for i, value in enumerate(lst):
            if i:
                out.append(separator)
            try:
                self.value(value, level + 1)
            except BaseException as exc:
                exc.add_note(f'when serializing {type(lst).__name__} item {i}')
                raise
        if self.indent is not None:
            out.append('\n' + self.indent * level)
        out.append(']')
        self.unmark(markerid)

    def object(self, dct, level):
        out = self.out
        if not (_size(dct) if self.whole else dct):
            out.append('{}')
            return
        markerid = self.mark(dct)
        out.append('{')
        item_separator = self.encoder.item_separator
        newline_indent = None
        if self.indent is not None:
            newline_indent = '\n' + self.indent * (level + 1)
            item_separator = item_separator + newline_indent
        first = True
        if self.encoder.sort_keys:
            items = sorted(dct.items())
        else:
            items = dct.items()
        for key, value in items:
            if isinstance(key, str):
                pass
            # JavaScript is weakly typed for these, so it makes sense to
            # also allow them.  Many encoders seem to do something like this.
            elif isinstance(key, float):
                key = self.floatstr(key)
            elif key is True:
                key = 'true'
            elif key is False:
                key = 'false'
            elif key is None:
                key = 'null'
            elif isinstance(key, int):
                key = str(int(key))
            elif self.encoder.skipkeys:
                continue
            else:
                raise TypeError(f'keys must be str, int, float, bool or None, '
                                f'not {type(key).__name__}')
            if first:
                first = False
                if newline_indent is not None:
                    out.append(newline_indent)
            else:
                out.append(item_separator)
            out.append(self.string(key))
            out.append(self.encoder.key_separator)
            try:
                self.value(value, level + 1)
            except BaseException as exc:
                exc.add_note(f'when serializing {type(dct).__name__} item {key!r}')
                raise
        if not first and newline_indent is not None:
            out.append('\n' + self.indent * level)
        out.append('}')
        self.unmark(markerid)

    def value(self, o, level):
        if isinstance(o, str):
            self.out.append(self.string(o))
        elif o is None:
            self.out.append('null')
        elif o is True:
            self.out.append('true')
        elif o is False:
            self.out.append('false')
        elif isinstance(o, int):
            # Subclasses of int/float may override __repr__, but we still
            # want to encode them as integers/floats in JSON. One example
            # within the standard library is IntEnum.
            self.out.append(str(int(o)))
        elif isinstance(o, float):
            # see comment above for int
            self.out.append(self.floatstr(o))
        elif isinstance(o, (list, tuple)):
            self.array(o, level)
        elif isinstance(o, dict):
            self.object(o, level)
        else:
            markerid = self.mark(o)
            if self.encoder._snk_default is not None:
                newobj = self.encoder._snk_default(o)
            else:
                newobj = self.encoder.default(o)
            try:
                self.value(newobj, level)
            except BaseException as exc:
                exc.add_note(f'when serializing {type(o).__name__} object')
                raise
            self.unmark(markerid)
