# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The built-in ascii() of dynamic code (compiler/ocaml/src/syntax/small_forms.ml)."""


def ascii(obj, /):
    """Return an ASCII-only representation of an object."""
    text = repr(obj)
    return text if text.isascii() else escaped(text)


def escaped(text):
    """A text with what is not ASCII as escapes"""
    out = []
    for c in text:
        n = ord(c)
        if n < 0x80:
            out.append(c)
        elif n < 0x100:
            out.append(f"\\x{n:02x}")
        elif n < 0x10000:
            out.append(f"\\u{n:04x}")
        else:
            out.append(f"\\U{n:08x}")
    return "".join(out)
