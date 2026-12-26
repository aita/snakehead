# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""string for dynamic code: Template, whose mapping holds values of any types and whose substitute() takes keywords
(compiler/ocaml/src/syntax/twins.ml). A class derived from it is a TypeError when it is made: the pattern is fixed.

The messages and the docstrings are CPython 3.14's Lib/string/__init__.py. Copyright (c) 2001 Python Software Foundation;
All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository). Changes: a scanner instead of the compiled regular expression.
"""


def _is_start(c):
    return c == "_" or c.isascii() and c.isalpha()


def _is_id(c):
    return c == "_" or c.isascii() and c.isalnum()


class Template:
    """A string class for supporting $-substitutions."""

    def __init__(self, template):
        if type(self) is not Template:
            raise TypeError("a class derived from string.Template is not supported by Snakehead yet")
        self.template = template

    def _pieces(self):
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
            if t[k:k + 1] == "$":
                yield "$", None, True
                i = k + 1
                continue
            braced = t[k:k + 1] == "{"
            if braced:
                k += 1
            first = k
            if k < n and _is_start(t[k]):
                while k < n and _is_id(t[k]):
                    k += 1
            if k == first or braced and t[k:k + 1] != "}":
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
        raise ValueError("Invalid placeholder in string: line %d, col %d" % (lineno, colno))

    def substitute(self, mapping=None, /, **kws):
        out = []
        for text, name, valid in self._pieces():
            if not valid:
                self._invalid(text)
            if name is None:
                out.append(text)
            elif name in kws:
                out.append(str(kws[name]))
            elif mapping is None:
                raise KeyError(name)
            else:
                out.append(str(mapping[name]))
        return "".join(out)

    def safe_substitute(self, mapping=None, /, **kws):
        out = []
        for text, name, valid in self._pieces():
            if not valid:
                out.append("$")
            elif name is None:
                out.append(text)
            elif name in kws:
                out.append(str(kws[name]))
            else:
                try:
                    out.append(text if mapping is None else str(mapping[name]))
                except KeyError:
                    out.append(text)
        return "".join(out)

    def is_valid(self):
        for _, _, valid in self._pieces():
            if not valid:
                return False
        return True

    def get_identifiers(self):
        ids = []
        for _, name, _ in self._pieces():
            if name is not None and name not in ids:
                ids.append(name)
        return ids
