# SPDX-License-Identifier: MIT
# snakehead: mode=python
from enum import StrEnum, auto
import json, enum
class S(StrEnum):
    A = "a"
    LONG = "long word"
class J(enum.IntEnum):
    X = auto()
    Y = auto()
s = S.A
def f(x: str) -> str: return x + "!"
def g(x):
    if isinstance(x, str): return "str " + x
    return "no"
def m(x):
    match x:
        case S.LONG: return 1
        case "a": return 2
        case str(): return 3
        case _: return 4
tests = [
    lambda: (str(s), repr(s), f"{s}", f"{s:>3}", "%s %r" % (s, s)),
    lambda: (s == "a", "a" == s, s != "b", s < "b", "b" > s, s is S("a")),
    lambda: s + "b",
    lambda: "b" + s,
    lambda: s * 3,
    lambda: (len(S.LONG), S.LONG[0], S.LONG[1:3], "w" in S.LONG, S.LONG in "a long word!"),
    lambda: S.LONG.upper(),
    lambda: S.LONG.split(),
    lambda: S.LONG.split("o", 1),
    lambda: S.LONG.replace("o", "0"),
    lambda: ",".join([S.A, "x"]),
    lambda: S.A.join(["1", "2"]),
    lambda: {"a": 1}[s],
    lambda: {S.A: 1}["a"],
    lambda: {S.A: 1, "a": 2},
    lambda: ("a" in {S.A}, S.A in ["a"], hash(s) == hash("a")),
    lambda: sorted(["b", S.A, S.LONG]),
    lambda: (isinstance(s, str), isinstance(s, S), isinstance(s, int)),
    lambda: (f(s), g(s), g(1)),
    lambda: (m(s), m(S.LONG), m("q"), m(1)),
    lambda: "abc".startswith(s),
    lambda: "banana".count(s),
    lambda: "banana".split(s),
    lambda: json.dumps({s: [S.LONG]}),
    lambda: [c for c in S.LONG][:3],
    lambda: s + 1,
    lambda: s < 1,
    lambda: (S.A.name, S.A.value, list(S), type(s)),
    lambda: (J.X + J.Y, list(J), J.Y),
    lambda: S("zz"),
    lambda: S.LONG.title().encode(),
    lambda: getattr(s, "value"),
    lambda: "{}-{:3}|".format(s, s),
    lambda: int("7" + S.A.replace("a", "1")),
    lambda: S.A.isalpha(),
    lambda: bool(s),
    lambda: print(s, S.LONG, sep=str(S.A)),
    lambda: ord(s),
    lambda: {**{"k": S.A}}["k"] == "a",
    lambda: "abc".find(s),
    lambda: str(s) is not None and type(str(s)).__name__,
    lambda: "x".ljust(3, s),
    lambda: "a-b".partition("-")[0] == s,
    lambda: dict(a=1)[s],
]
for i, t in enumerate(tests):
    try: print(i, t())
    except Exception as e: print(i, type(e).__name__, e)
