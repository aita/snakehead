# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The docstrings of dynamic code's functions and classes held as values: g.__doc__ (compiler/ocaml/src/syntax/docs.ml). Each module
of the program notes what it defines, by the names that a function value and a class know: their __qualname__."""

from _dyn_class_parts import attributes

_noted = {}


def note(module, docs):
    for name in docs:
        held = _noted.setdefault(name, [])
        if (module, docs[name]) not in held:  # (each line of the prompt says it again)
            held.append((module, docs[name]))


def doc_of(x):
    if isinstance(x, type):
        name = x.__qualname__
        for module, doc in _noted.get(name, []):
            if module == x.__module__:
                return doc
        raise TypeError(
            f"the __doc__ of the class '{name}' is not supported by Snakehead yet"
        )
    own = attributes(x)
    if own is not None and "__doc__" in own:
        return own["__doc__"]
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
            raise TypeError(
                f"the __doc__ of '{name}', which several modules define, is not supported by Snakehead yet"
            )
    return doc


def module_of(x):
    """x.__module__, x maybe a function"""
    if isinstance(x, type):
        return x.__module__
    name = getattr(x, "__qualname__", None)
    if name is None:
        return type(x).__module__
    own = attributes(x)
    if own is not None and "__module__" in own:
        return own["__module__"]
    found = _noted.get(name)
    if found is None:
        raise TypeError(f"the __module__ of '{name}' is not supported by Snakehead yet")
    if len(found) > 1:
        raise TypeError(
            f"the __module__ of '{name}', which several modules define, is not supported by Snakehead yet"
        )
    return found[0][0]
