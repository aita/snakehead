# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""string for dynamic code: Template, whose mapping holds values of any types and whose substitute() takes keywords, and Formatter
(compiler/ocaml/src/syntax/twins.ml). A class derived from it is a TypeError when it is made: the pattern is fixed.

The messages and the docstrings are CPython 3.14's Lib/string/__init__.py. Copyright (c) 2001 Python Software Foundation;
All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository). Changes: a scanner instead of the compiled regular expression;
_string's two functions written out.
"""

from _dyn_ascii import ascii


def _is_start(c):
    return c == "_" or c.isascii() and c.isalpha()


def _is_id(c):
    return c == "_" or c.isascii() and c.isalnum()


_nothing = {}


class Template:
    """A string class for supporting $-substitutions."""

    def __init__(self, template):
        if type(self) is not Template:
            raise TypeError(
                "a class derived from string.Template is not supported by Snakehead yet"
            )
        self.template = template
        self._snk_read = None    # the text that _snk_parts are the parts of
        self._snk_parts = []

    def _snk_known(self):
        """_snk_pieces() of the template as it is now, read once"""
        if self._snk_read is not self.template:
            self._snk_parts = list(self._snk_pieces())
            self._snk_read = self.template
        return self._snk_parts

    def _snk_pieces(self):
        """The template's parts in turn: (what stands there, its identifier or None, whether it is valid)"""
        t = self.template
        n = len(t)
        i = 0
        while i < n:
            j = t.find("$", i)
            if j < 0:
                yield t[i:], None, True
                return
            if j > i:
                yield t[i:j], None, True
            k = j + 1
            if t[k : k + 1] == "$":
                yield "$", None, True
                i = k + 1
                continue
            braced = t[k : k + 1] == "{"
            if braced:
                k += 1
            first = k
            if k < n and _is_start(t[k]):
                while k < n and _is_id(t[k]):
                    k += 1
            if k == first or braced and t[k : k + 1] != "}":
                yield j + 1, None, False
                i = j + 1
                continue
            name = t[first:k]
            if braced:
                k += 1
            yield t[j:k], name, True
            i = k

    def _invalid(self, i):
        lines = self.template[:i].splitlines(keepends=True)
        if not lines:
            colno = 1
            lineno = 1
        else:
            colno = i - len("".join(lines[:-1]))
            lineno = len(lines)
        raise ValueError(
            "Invalid placeholder in string: line %d, col %d" % (lineno, colno)
        )

    def substitute(self, mapping=_nothing, /, **kws):
        out = []
        for text, name, valid in self._snk_known():
            if not valid:
                self._invalid(text)
            if name is None:
                out.append(text)
            elif name in kws:
                out.append(str(kws[name]))
            else:
                out.append(str(mapping[name]))
        return "".join(out)

    def safe_substitute(self, mapping=_nothing, /, **kws):
        out = []
        for text, name, valid in self._snk_known():
            if not valid:
                out.append("$")
            elif name is None:
                out.append(text)
            elif name in kws:
                out.append(str(kws[name]))
            else:
                try:
                    out.append(str(mapping[name]))
                except KeyError:
                    out.append(text)
        return "".join(out)

    def is_valid(self):
        for _, _, valid in self._snk_known():
            if not valid:
                return False
        return True

    def get_identifiers(self):
        ids = []
        for _, name, _ in self._snk_known():
            if name is not None and name not in ids:
                ids.append(name)
        return ids


def _parsed(text):
    """_string.formatter_parser(text): (literal text, field name or None, format spec, conversion) each"""
    if not isinstance(text, str):
        raise TypeError(f"expected str, got {type(text).__name__}")
    found = []
    at = 0
    end = len(text)
    while at < end:
        start = at
        while at < end and text[at] != "{" and text[at] != "}":
            at += 1
        literal = text[start:at]
        if at == end:
            found.append((literal, None, None, None))
            break
        brace = text[at]
        at += 1
        if at < end and text[at] == brace:  # (doubled: one of them)
            found.append((literal + brace, None, None, None))
            at += 1
            continue
        if brace == "}":
            raise ValueError("Single '}' encountered in format string")
        if at == end:
            raise ValueError("Single '{' encountered in format string")
        name_start = at
        depth = 1
        inside = False  # (in the brackets of a name's [key])
        while at < end:
            c = text[at]
            if c == "[":
                inside = True
            elif c == "]":
                inside = False
            elif inside:
                pass
            elif c == "{":
                raise ValueError("unexpected '{' in field name")
            elif c == "}" or c == ":" or c == "!":
                break
            at += 1
        if at == end:
            raise ValueError("expected '}' before end of string")
        name = text[name_start:at]
        conversion = None
        if text[at] == "!":
            if at + 1 >= end:
                raise ValueError("end of string while looking for conversion specifier")
            conversion = text[at + 1]
            at += 2
            if at >= end:
                raise ValueError("unmatched '{' in format spec")
            if text[at] != ":" and text[at] != "}":
                raise ValueError("expected ':' after conversion specifier")
        spec = ""
        if text[at] == ":":
            at += 1
            spec_start = at
            while at < end:
                if text[at] == "{":
                    depth += 1
                elif text[at] == "}":
                    depth -= 1
                    if depth == 0:
                        break
                at += 1
            if at == end:
                raise ValueError("unmatched '{' in format spec")
            spec = text[spec_start:at]
        at += 1
        found.append((literal, name, spec, conversion))
    return iter(found)


def _number(text):
    return int(text) if text.isascii() and text.isdigit() else text


def _name_split(name):
    """_string.formatter_field_name_split(name): the argument, an int or a name, and (is it an attribute, its name or key) each"""
    at = 0
    end = len(name)
    while at < end and name[at] != "." and name[at] != "[":
        at += 1
    first = _number(name[:at])
    rest = []
    while at < end:
        c = name[at]
        at += 1
        start = at
        if c == ".":
            while at < end and name[at] != "." and name[at] != "[":
                at += 1
            key = name[start:at]
        elif c == "[":
            while at < end and name[at] != "]":
                at += 1
            if at == end:
                raise ValueError("Missing ']' in format string")
            key = _number(name[start:at])
            at += 1
        else:
            raise ValueError("Only '.' or '[' may follow ']' in format field specifier")
        if key == "":
            raise ValueError("Empty attribute in format string")
        rest.append((c == ".", key))
    return first, rest


class Formatter:
    def format(self, format_string, /, *args, **kwargs):
        return self.vformat(format_string, args, kwargs)

    def vformat(self, format_string, args, kwargs):
        used_args = set()
        result, _ = self._vformat(format_string, args, kwargs, used_args, 2)
        self.check_unused_args(used_args, args, kwargs)
        return result

    def _vformat(
        self, format_string, args, kwargs, used_args, recursion_depth, auto_arg_index=0
    ):
        if recursion_depth < 0:
            raise ValueError("Max string recursion exceeded")
        result = []
        for literal_text, field_name, format_spec, conversion in self.parse(
            format_string
        ):
            # output the literal text
            if literal_text:
                result.append(literal_text)

            # if there's a field, output it
            if field_name is not None:
                # this is some markup, find the object and do
                #  the formatting
                # handle arg indexing when empty field first parts are given.
                field_first, _ = _name_split(field_name)
                if field_first == "":
                    if auto_arg_index is False:
                        raise ValueError(
                            "cannot switch from manual field "
                            "specification to automatic field "
                            "numbering"
                        )
                    field_name = str(auto_arg_index) + field_name
                    auto_arg_index += 1
                elif isinstance(field_first, int):
                    if auto_arg_index:
                        raise ValueError(
                            "cannot switch from automatic field "
                            "numbering to manual field "
                            "specification"
                        )
                    # disable auto arg incrementing, if it gets
                    # used later on, then an exception will be raised
                    auto_arg_index = False

                # given the field_name, find the object it references
                #  and the argument it came from
                obj, arg_used = self.get_field(field_name, args, kwargs)
                used_args.add(arg_used)

                # do any conversion on the resulting object
                obj = self.convert_field(obj, conversion)

                # expand the format spec, if needed
                format_spec, auto_arg_index = self._vformat(
                    format_spec,
                    args,
                    kwargs,
                    used_args,
                    recursion_depth - 1,
                    auto_arg_index=auto_arg_index,
                )

                # format the object and append to the result
                result.append(self.format_field(obj, format_spec))

        return "".join(result), auto_arg_index

    def get_value(self, key, args, kwargs):
        if isinstance(key, int):
            return args[key]
        else:
            return kwargs[key]

    def check_unused_args(self, used_args, args, kwargs):
        pass

    def format_field(self, value, format_spec):
        return format(value, format_spec)

    def convert_field(self, value, conversion):
        # do any conversion on the resulting object
        if conversion is None:
            return value
        elif conversion == "s":
            return str(value)
        elif conversion == "r":
            return repr(value)
        elif conversion == "a":
            return ascii(value)
        raise ValueError("Unknown conversion specifier {0!s}".format(conversion))

    # returns an iterable that contains tuples of the form:
    # (literal_text, field_name, format_spec, conversion)
    # literal_text can be zero length
    # field_name can be None, in which case there's no
    #  object to format and output
    # if field_name is not None, it is looked up, formatted
    #  with format_spec and conversion and then used
    def parse(self, format_string):
        return _parsed(format_string)

    # given a field_name, find the object it references.
    #  field_name:   the field being looked up, e.g. "0.name"
    #                 or "lookup[3]"
    #  used_args:    a set of which args have been used
    #  args, kwargs: as passed in to vformat
    def get_field(self, field_name, args, kwargs):
        first, rest = _name_split(field_name)

        obj = self.get_value(first, args, kwargs)

        # loop through the rest of the field_name, doing
        #  getattr or getitem as needed
        for is_attr, i in rest:
            if is_attr:
                obj = getattr(obj, i)
            else:
                obj = obj[i]

        return obj, first
