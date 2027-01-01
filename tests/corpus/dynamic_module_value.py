# snakehead: mode=python
"""A module as a value: an argument, a variable, an item, a class attribute; one object wherever it is read."""
from __future__ import annotations

import base64 as b
import math
import pickle
import textwrap


def dump(module, x):
    return module.dumps(x, 2)


def shadow(pickle, name):
    return getattr(pickle, name)


def inner():
    import json as j
    return [j, b]


print(dump(pickle, [1]))
print(shadow(pickle, "loads")(pickle.dumps((1, "a"))))
m = pickle
print(repr(m)[:16], m.__name__, m is pickle, m == pickle, m is b, type(m).__name__)
print(m.HIGHEST_PROTOCOL, m.PickleError is pickle.PickleError)
j, k = inner()
print(j.dumps({"a": [1, None]}), k.b64encode(b"xyz"), str(j)[:14])
print(hasattr(m, "dumps"), hasattr(m, "encode"), getattr(m, "encode", 7))
try:
    m.encode
except AttributeError as e:
    print("AttributeError:", e)
for lib in [math, textwrap]:
    print(lib.__name__, getattr(lib, "sqrt", None) is not None)
print(textwrap.dedent("  a"), (lambda t: t.dedent("  b"))(textwrap))
if m is not None and m:
    print({"p": m}["p"].loads(b"N."))


class Codec:
    lib = pickle

    def __init__(self, lib=b):
        self.other = lib

    def go(self, x):
        return self.lib.loads(self.lib.dumps(x)), self.other.b64decode(b"eA==")


print(Codec().go({1: 2}))
print(m.sqrt if hasattr(m, "sqrt") else "none", (lambda q: q.sqrt(4))(math))
