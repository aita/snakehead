# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""The docstrings of dynamic code's functions and classes held as values: g.__doc__ (compiler/ocaml/src/syntax/docs.ml). Each module
of the program notes what it defines, by the names that a function value and a class know: their __qualname__."""

_noted = {}


def note(module, docs):
    for name in docs:
        _noted.setdefault(name, []).append((module, docs[name]))


def doc_of(x):
    if isinstance(x, type):
        name = x.__qualname__
        for module, doc in _noted.get(name, []):
            if module == x.__module__:
                return doc
        raise TypeError(f"the __doc__ of the class '{name}' is not supported by Snakehead yet")
    name = getattr(x, "__qualname__", None)
    if name is None:
        return doc_of(type(x))
    if name.endswith("<lambda>"):
        return None
    docs = _noted.get(name)
    if docs is None:
        raise TypeError(f"the __doc__ of '{name}' is not supported by Snakehead yet")
    doc = docs[0][1]
    for other in docs:
        if other[1] != doc:
            raise TypeError(f"the __doc__ of '{name}', which several modules define, is not supported by Snakehead yet")
    return doc
