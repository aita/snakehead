# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Support to pretty-print lists, tuples, & dictionaries recursively.

Very simple, but useful, especially in debugging data structures.

Classes
-------

PrettyPrinter()
    Handle pretty-printing operations onto a stream using a configured
    set of formatting parameters.

Functions
---------

pformat()
    Format a Python object into a pretty-printed representation.

pprint()
    Pretty-print a Python object to a stream [default is sys.stdout].

saferepr()
    Generate a 'standard' repr()-like value, but protect against recursive
    data structures.

Snakehead: dicts, lists, tuples, sets, frozensets and strs are laid out; any other object is its
repr() on one line, a dataclass and an object of collections too. With no stream, what is printed
goes to print().

Adapted from CPython 3.14's Lib/pprint.py.
Author:      Fred L. Drake, Jr.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: dynamic code with typeshed's types on the public signatures; what is
laid out told by the type and not by its __repr__; no regular expressions; the format() of an
item called directly where no class overrides it.
"""

from typing import Any

__all__ = ["pprint","pformat","isreadable","isrecursive","saferepr",
           "PrettyPrinter", "pp"]


class _Output:
    "The standard output, as a stream"

    def write(self, text):
        print(text, end="")


class _Text:
    "io.StringIO, as far as pformat() writes into one"

    def __init__(self):
        self._snk_parts = []

    def write(self, text):
        self._snk_parts.append(text)

    def getvalue(self):
        return "".join(self._snk_parts)


def pprint(object: Any, stream: Any = None, indent: int = 1, width: int = 80, depth: int | None = None, *,
           compact: bool = False, sort_dicts: bool = True, underscore_numbers: bool = False) -> None:
    """Pretty-print a Python object to a stream [default is sys.stdout]."""
    printer = PrettyPrinter(
        stream=stream, indent=indent, width=width, depth=depth,
        compact=compact, sort_dicts=sort_dicts,
        underscore_numbers=underscore_numbers)
    printer.pprint(object)


def pformat(object: Any, indent: int = 1, width: int = 80, depth: int | None = None, *,
            compact: bool = False, sort_dicts: bool = True, underscore_numbers: bool = False) -> str:
    """Format a Python object into a pretty-printed representation."""
    return PrettyPrinter(indent=indent, width=width, depth=depth,
                         compact=compact, sort_dicts=sort_dicts,
                         underscore_numbers=underscore_numbers).pformat(object)


def pp(object: Any, stream: Any = None, indent: int = 1, width: int = 80, depth: int | None = None, *,
       compact: bool = False, sort_dicts: bool = False, underscore_numbers: bool = False) -> None:
    """Pretty-print a Python object"""
    pprint(object, stream, indent, width, depth, compact=compact, sort_dicts=sort_dicts,
           underscore_numbers=underscore_numbers)


def saferepr(object: Any) -> str:
    """Version of repr() which can handle recursive data structures."""
    return PrettyPrinter()._safe_repr(object, {}, None, 0)[0]


def isreadable(object: Any) -> bool:
    """Determine if saferepr(object) is readable by eval()."""
    return PrettyPrinter()._safe_repr(object, {}, None, 0)[1]


def isrecursive(object: Any) -> bool:
    """Determine if object requires a recursive representation."""
    return PrettyPrinter()._safe_repr(object, {}, None, 0)[2]


class _safe_key:
    """Helper function for key functions when sorting unorderable objects.

    The wrapped-object will fallback to a Py2.x style comparison for
    unorderable types (sorting first comparing the type name and then by
    the obj ids).  Does not work recursively, so dict.items() must have
    _safe_key applied to both the key and the value.

    """

    def __init__(self, obj):
        self.obj = obj

    def __lt__(self, other):
        try:
            return self.obj < other.obj
        except TypeError:
            return ((str(type(self.obj)), id(self.obj)) < \
                    (str(type(other.obj)), id(other.obj)))


def _words(line):
    "Each run of what is not whitespace, with the whitespace after it"
    parts = []
    start = i = 0
    while i < len(line):
        while i < len(line) and not line[i].isspace():
            i += 1
        while i < len(line) and line[i].isspace():
            i += 1
        parts.append(line[start:i])
        start = i
    return parts


def _safe_tuple(t):
    "Helper function for comparing 2-tuples"
    return _safe_key(t[0]), _safe_key(t[1])


def _snk_sorted_keys(object: Any) -> Any:
    "The dict's keys in their order, where they are strs alone or ints alone, which need no _safe_key; else None"
    keys = list(object)
    if len(keys) > 1:
        typ = type(keys[0])
        if typ is not str and typ is not int:
            return None
        for k in keys:
            if type(k) is not typ:
                return None
        keys.sort()
    return keys


def _snk_sorted_items(object: Any) -> Any:
    keys = _snk_sorted_keys(object)
    if keys is None:
        return sorted(object.items(), key=_safe_tuple)
    return [(k, object[k]) for k in keys]


class PrettyPrinter:
    def __init__(self, indent: Any = 1, width: Any = 80, depth: int | None = None, stream: Any = None, *,
                 compact: bool = False, sort_dicts: bool = True, underscore_numbers: bool = False) -> None:
        """Handle pretty printing operations onto a stream using a set of
        configured parameters.

        indent
            Number of spaces to indent for each level of nesting.

        width
            Attempted maximum number of columns in the output.

        depth
            The maximum depth to print out nested structures.

        stream
            The desired output stream.  If omitted (or false), the standard
            output stream available at construction will be used.

        compact
            If true, several items will be combined in one line.

        sort_dicts
            If true, dict keys are sorted.

        underscore_numbers
            If true, digit groups are separated with underscores.

        """
        indent = int(indent)
        width = int(width)
        if indent < 0:
            raise ValueError('indent must be >= 0')
        if depth is not None and depth <= 0:
            raise ValueError('depth must be > 0')
        if not width:
            raise ValueError('width must be != 0')
        self._depth = depth
        self._indent_per_level = indent
        self._width = width
        self._stream = _Output() if stream is None else stream
        self._readable = True
        self._recursive = False
        self._compact = bool(compact)
        self._sort_dicts = sort_dicts
        self._underscore_numbers = underscore_numbers
        self._snk_plain: bool = False   # (asked at each beginning: _snk_unchanged)

    def pprint(self, object: Any) -> None:
        self._snk_plain = self._snk_unchanged()
        self._format(object, self._stream, 0, 0, {}, 0)
        self._stream.write("\n")

    def pformat(self, object: Any) -> str:
        sio = _Text()
        self._snk_plain = self._snk_unchanged()
        self._format(object, sio, 0, 0, {}, 0)
        return sio.getvalue()

    def isrecursive(self, object: Any) -> bool:
        return self.format(object, {}, 0, 0)[2]

    def isreadable(self, object: Any) -> bool:
        s, readable, recursive = self.format(object, {}, 0, 0)
        return readable and not recursive

    def _format(self, object, stream, indent, allowance, context, level):
        objid = id(object)
        if objid in context:
            stream.write(_recursion(object))
            self._recursive = True
            self._readable = False
            return
        rep = self._repr(object, context, level)
        max_width = self._width - indent - allowance
        if len(rep) > max_width:
            typ = type(object)
            p = (self._pprint_dict if typ is dict else self._pprint_list if typ is list else
                 self._pprint_tuple if typ is tuple else self._pprint_str if typ is str else
                 self._pprint_set if typ is set or typ is frozenset else None)
            if p is not None:
                context[objid] = 1
                p(object, stream, indent, allowance, context, level + 1)
                del context[objid]
                return
        stream.write(rep)

    def _pprint_dict(self, object, stream, indent, allowance, context, level):
        write = stream.write
        write('{')
        if self._indent_per_level > 1:
            write((self._indent_per_level - 1) * ' ')
        length = len(object)
        if length:
            if self._sort_dicts:
                items = _snk_sorted_items(object)
            else:
                items = object.items()
            self._format_dict_items(items, stream, indent, allowance + 1,
                                    context, level)
        write('}')

    def _pprint_list(self, object, stream, indent, allowance, context, level):
        stream.write('[')
        self._format_items(object, stream, indent, allowance + 1,
                           context, level)
        stream.write(']')

    def _pprint_tuple(self, object, stream, indent, allowance, context, level):
        stream.write('(')
        endchar = ',)' if len(object) == 1 else ')'
        self._format_items(object, stream, indent, allowance + len(endchar),
                           context, level)
        stream.write(endchar)

    def _pprint_set(self, object, stream, indent, allowance, context, level):
        if not len(object):
            stream.write(repr(object))
            return
        typ = type(object)
        if typ is set:
            stream.write('{')
            endchar = '}'
        else:
            stream.write(typ.__name__ + '({')
            endchar = '})'
            indent += len(typ.__name__) + 1
        object = sorted(object, key=_safe_key)
        self._format_items(object, stream, indent, allowance + len(endchar),
                           context, level)
        stream.write(endchar)

    def _pprint_str(self, object, stream, indent, allowance, context, level):
        write = stream.write
        if not len(object):
            write(repr(object))
            return
        chunks = []
        lines = object.splitlines(True)
        if level == 1:
            indent += 1
            allowance += 1
        max_width1 = max_width = self._width - indent
        for i, line in enumerate(lines):
            rep = repr(line)
            if i == len(lines) - 1:
                max_width1 -= allowance
            if len(rep) <= max_width1:
                chunks.append(rep)
            else:
                parts = _words(line)
                max_width2 = max_width
                current = ''
                for j, part in enumerate(parts):
                    candidate = current + part
                    if j == len(parts) - 1 and i == len(lines) - 1:
                        max_width2 -= allowance
                    if len(repr(candidate)) > max_width2:
                        if current:
                            chunks.append(repr(current))
                        current = part
                    else:
                        current = candidate
                if current:
                    chunks.append(repr(current))
        if len(chunks) == 1:
            write(rep)
            return
        if level == 1:
            write('(')
        for i, rep in enumerate(chunks):
            if i > 0:
                write('\n' + ' '*indent)
            write(rep)
        if level == 1:
            write(')')

    def _format_dict_items(self, items, stream, indent, allowance, context,
                           level):
        write = stream.write
        indent += self._indent_per_level
        delimnl = ',\n' + ' ' * indent
        last_index = len(items) - 1
        for i, (key, ent) in enumerate(items):
            last = i == last_index
            rep = self._repr(key, context, level)
            write(rep)
            write(': ')
            self._format(ent, stream, indent + len(rep) + 2,
                         allowance if last else 1,
                         context, level)
            if not last:
                write(delimnl)

    def _format_items(self, items, stream, indent, allowance, context, level):
        write = stream.write
        indent += self._indent_per_level
        if self._indent_per_level > 1:
            write((self._indent_per_level - 1) * ' ')
        delimnl = ',\n' + ' ' * indent
        delim = ''
        width = max_width = self._width - indent + 1
        it = iter(items)
        try:
            next_ent = next(it)
        except StopIteration:
            return
        last = False
        while not last:
            ent = next_ent
            try:
                next_ent = next(it)
            except StopIteration:
                last = True
                max_width -= allowance
                width -= allowance
            if self._compact:
                rep = self._repr(ent, context, level)
                w = len(rep) + 2
                if width < w:
                    width = max_width
                    if delim:
                        delim = delimnl
                if width >= w:
                    width -= w
                    write(delim)
                    delim = ', '
                    write(rep)
                    continue
            write(delim)
            delim = delimnl
            self._format(ent, stream, indent,
                         allowance if last else 1,
                         context, level)

    def _repr(self, object, context, level):
        repr, readable, recursive = self._snk_item(object, context if self._snk_plain else context.copy(),
                                                   self._depth, level)
        if not readable:
            self._readable = False
        if recursive:
            self._recursive = True
        return repr

    def format(self, object: Any, context: Any, maxlevels: Any, level: Any) -> Any:
        """Format object for a specific context, returning a string
        and flags indicating whether the representation is 'readable'
        and whether the object represents a recursive construct.
        """
        return self._safe_repr(object, context, maxlevels, level)

    def _safe_repr(self, object, context, maxlevels, level):
        self._snk_plain = self._snk_unchanged()
        return self._snk_safe_repr(object, context, maxlevels, level)

    def _snk_unchanged(self) -> bool:
        "Whether format() is the one here: of no class below this one, and of no value set on the object"
        return type(self) is PrettyPrinter and "format" not in vars(self)

    def _snk_item(self, object: Any, context: Any, maxlevels: Any, level: Any) -> tuple[Any, Any, Any]:
        "format() of an item, without a call by name where no class overrides it"
        if self._snk_plain:
            return self._snk_safe_repr(object, context, maxlevels, level)
        rep, readable, recursive = self.format(object, context, maxlevels, level)
        return rep, readable, recursive

    def _snk_put(self, out: list[str], object: Any, context: Any, path: list[Any], maxlevels: Any, level: int) -> int:
        """What _snk_safe_repr() gives where no class overrides format(), into the one list that is joined at the end: 1 where it is not
        readable, 2 where it is recursive too. path: the ids of the containers around, which `context` has not"""
        typ = type(object)
        if typ is str:
            out.append(repr(object))
            return 0
        if typ is int:
            out.append(f"{object:_d}" if self._underscore_numbers else repr(object))
            return 0
        if typ is dict:
            if not object:
                out.append("{}")
                return 0
        elif typ is list or typ is tuple:
            if not object:
                out.append("[]" if typ is list else "()")
                return 0
        else:
            rep: Any = repr(object)
            out.append(rep)
            return 0 if rep != '' and not rep.startswith('<') else 1
        objid = id(object)
        inside = objid in path or bool(context) and objid in context
        if maxlevels and level >= maxlevels:
            out.append("{...}" if typ is dict else "[...]" if typ is list else "(...,)" if len(object) == 1 else "(...)")
            return 3 if inside else 1
        if inside:
            out.append(_recursion(object))
            return 3
        path.append(objid)
        flags = 0
        level += 1
        first = True
        if typ is dict:
            out.append("{")
            keys = _snk_sorted_keys(object) if self._sort_dicts else None
            if keys is not None:
                for k in keys:
                    if not first:
                        out.append(", ")
                    first = False
                    flags |= self._snk_put(out, k, context, path, maxlevels, level)
                    out.append(": ")
                    flags |= self._snk_put(out, object[k], context, path, maxlevels, level)
            else:
                for k, v in sorted(object.items(), key=_safe_tuple) if self._sort_dicts else object.items():
                    if not first:
                        out.append(", ")
                    first = False
                    flags |= self._snk_put(out, k, context, path, maxlevels, level)
                    out.append(": ")
                    flags |= self._snk_put(out, v, context, path, maxlevels, level)
            out.append("}")
        else:
            out.append("[" if typ is list else "(")
            for o in object:
                if not first:
                    out.append(", ")
                first = False
                flags |= self._snk_put(out, o, context, path, maxlevels, level)
            out.append("]" if typ is list else ",)" if len(object) == 1 else ")")
        path.pop()
        return flags

    def _snk_safe_repr(self, object: Any, context: Any, maxlevels: Any, level: Any) -> tuple[Any, Any, Any]:
        # Return triple (repr_string, isreadable, isrecursive).
        if self._snk_plain:
            out: list[str] = []
            flags = self._snk_put(out, object, context, [], maxlevels, level)
            return out[0] if len(out) == 1 else "".join(out), flags & 1 == 0, flags & 2 != 0
        typ = type(object)
        if typ is int:
            if self._underscore_numbers:
                return f"{object:_d}", True, False
            else:
                return repr(object), True, False

        if typ is dict:
            if not object:
                return "{}", True, False
            objid = id(object)
            if maxlevels and level >= maxlevels:
                return "{...}", False, objid in context
            if objid in context:
                return _recursion(object), False, True
            context[objid] = 1
            readable = True
            recursive = False
            components: list[str] = []
            level += 1
            if self._sort_dicts:
                items = _snk_sorted_items(object)
            else:
                items = object.items()
            for k, v in items:
                krepr, kreadable, krecur = self._snk_item(
                    k, context, maxlevels, level)
                vrepr, vreadable, vrecur = self._snk_item(
                    v, context, maxlevels, level)
                components.append(f"{krepr}: {vrepr}")
                readable = readable and kreadable and vreadable
                if krecur or vrecur:
                    recursive = True
            del context[objid]
            return "{" + ", ".join(components) + "}", readable, recursive

        if typ is list or typ is tuple:
            if typ is list:
                if not object:
                    return "[]", True, False
                opening, closing = "[", "]"
            elif len(object) == 1:
                opening, closing = "(", ",)"
            else:
                if not object:
                    return "()", True, False
                opening, closing = "(", ")"
            objid = id(object)
            if maxlevels and level >= maxlevels:
                return f"{opening}...{closing}", False, objid in context
            if objid in context:
                return _recursion(object), False, True
            context[objid] = 1
            readable = True
            recursive = False
            components: list[str] = []
            level += 1
            for o in object:
                orepr, oreadable, orecur = self._snk_item(
                    o, context, maxlevels, level)
                components.append(orepr)
                if not oreadable:
                    readable = False
                if orecur:
                    recursive = True
            del context[objid]
            return f"{opening}{', '.join(components)}{closing}", readable, recursive

        rep = repr(object)
        return rep, (rep != '' and not rep.startswith('<')), False


def _recursion(object):
    return ("<Recursion on %s with id=%s>"
            % (type(object).__name__, id(object)))
