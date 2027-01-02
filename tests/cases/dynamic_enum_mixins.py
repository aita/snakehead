# snakehead: mode=python
# class S(str, Enum), class N(int, enum.Enum), class P(enum.IntFlag), and cls[name] in a class method of an Enum.
from enum import Enum
import enum, json
class S(str, Enum):
    OK = "ok"; BAD = "bad"
class N(int, enum.Enum):
    ONE = 1; TWO = 2
print(S.OK, repr(S.OK), S.OK == "ok", S("bad").name, f"{S.OK}|{S.OK!r}|{S.OK:>8}", S.OK.value, S.OK.upper(), "%s" % S.OK, isinstance(S.OK, str), {"ok": 1}[S.OK], json.dumps({"s": S.OK, "n": N.TWO}), "-".join(["a", S.BAD]))
print(N.ONE, N.TWO + 1, N(2), [N.ONE], N.ONE < N.TWO, f"{N.TWO}", [10, 20, 30][N.ONE], sorted([N.TWO, N.ONE]), list(S), len(N), N["ONE"] is N.ONE, str(N.TWO), int(N.TWO))
class P(enum.IntFlag): R = 4; W = 2; X = 1
print(P.R | P.X, P.R in (P.R | P.W), bool(P.R & P.W), P(6))


class Color(enum.Enum):
    RED = 1; GREEN = 2; BLUE = 3
    @property
    def hex(self): return {1: "f00", 2: "0f0", 3: "00f"}[self.value]
    @classmethod
    def parse(cls, s): return cls[s.upper()]
print(Color.RED, Color.parse("blue").hex, list(Color), Color(2).name, Color.RED in Color, len(Color))
