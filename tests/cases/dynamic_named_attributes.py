# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""getattr, setattr and hasattr by a name that the program writes out, vars() of one class again and again, zip of any number."""

from dataclasses import dataclass


class P:
    kind = "p"

    def __init__(self, x):
        self.x = x

    def m(self):
        return self.x

    @property
    def twice(self):
        return self.x * 2

    @property
    def none(self):
        raise AttributeError("none here")


@dataclass(frozen=True)
class F:
    x: int


class S:
    __slots__ = ("x",)

    def __init__(self, x):
        self.x = x


def tried(f):
    try:
        return f()
    except (AttributeError, TypeError) as e:
        return type(e).__name__ + ": " + str(e)


def look(o):
    return [
        tried(lambda: getattr(o, "x")),
        tried(lambda: getattr(o, "kind")),
        tried(lambda: getattr(o, "m")()),
        tried(lambda: getattr(o, "twice")),
        tried(lambda: getattr(o, "none")),
        tried(lambda: getattr(o, "gone")),
        tried(lambda: setattr(o, "x", 8)),
        tried(lambda: getattr(o, "x")),
        [
            hasattr(o, "x"),
            hasattr(o, "m"),
            hasattr(o, "twice"),
            hasattr(o, "none"),
            hasattr(o, "gone"),
        ],
    ]


for turn in range(2):
    for o in (P(1), F(2), S(3), P("t")):
        print(look(o))
p = P(1)
print(
    setattr(p, "new", 5),
    p.new,
    getattr(p, "new"),
    hasattr(p, "new"),
    hasattr(P(2), "new"),
)
for i in range(3):
    print(vars(p), len(vars(p)), vars(P(i)), sorted(vars(p)))
    print(tried(lambda: vars(i)))
xs = [1, 2, 3]
print([list(zip(*([xs] * n))) for n in range(1, 7)], list(zip(xs, [4, 5], (7, 8, 9))))
print([callable(f) for f in (look, P, p, p.m, len, 5)])
print([hex(v) for v in (0, 255, -1, 2**62, -(2**63), 2**64)], bin(10), oct(-9))
