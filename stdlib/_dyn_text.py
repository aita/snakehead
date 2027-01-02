# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""str(), repr() and ascii() of dynamic code whose __str__ and __repr__ may give an object of a class below str
(compiler/ocaml/src/syntax/str_results.ml): _snk_text_str, _snk_text_repr and _snk_text_format are those methods as the program wrote them.
"""
from _dyn_ascii import escaped


def checked(text, name):
    if not isinstance(text, str):
        raise TypeError(f"{name} returned non-string (type {type(text).__name__})")
    return text


def plain(text, name):
    """The str that it is or holds, for what takes the text alone"""
    return str.__str__(checked(text, name))


def str_of(x):
    """str(x)"""
    t = type(x)
    if hasattr(t, "_snk_text_str"):
        return checked(x._snk_text_str(), "__str__")
    if hasattr(t, "_snk_text_repr") and not isinstance(x, (str, bytes, bytearray, BaseException)) and not hasattr(x, "_name_"):
        return checked(x._snk_text_repr(), "__repr__")
    return str(x)


def repr_of(x):
    """repr(x)"""
    return checked(x._snk_text_repr(), "__repr__") if hasattr(type(x), "_snk_text_repr") else repr(x)


def ascii_of(x):
    """ascii(x)"""
    text = repr_of(x)
    return text if text.isascii() else escaped(text)


def format_of(x, spec=""):
    """format(x, spec)"""
    if hasattr(type(x), "_snk_text_format"):
        return checked(x._snk_text_format(spec), "__format__")
    return str_of(x) if spec == "" else format(x, spec)


def percent(x, how):
    """"%s" % x, "%r" % x or "%a" % x, by the first letter of str, repr and ascii"""
    if isinstance(x, tuple):
        return "%s" % x if how == "s" else "%r" % x if how == "r" else "%a" % x
    return str_of(x) if how == "s" else repr_of(x) if how == "r" else ascii_of(x)
