"""Unions whose members may be equal, inside tuples, dicts, dataclasses and Optionals."""
from dataclasses import dataclass


@dataclass
class R:
    v: int | float | None
    w: list[int | float | str]


ts: list[tuple[int | float, str]] = [(1, "a"), (2.0, "b")]
q: tuple[int | float, str] = (2, "b")
print(q in ts, ts.index(q), ts.count((1.0, "a")))
ds: dict[str, int | float] = {"a": 1, "b": 2.5}
es: dict[str, int | float] = {"a": 1.0, "b": 2.5}
k: tuple[str, int | float] = ("a", 1.0)
v: int | float = 1.0
print(ds == es, v in ds.values(), k in ds.items(), R(1, [2]) == R(1.0, [2.0]), R(None, [2]) == R(0, [2]), R(1, ["x"]) in [R(1.0, ["x"])])
tt: tuple[int | float, ...] = (1, 2.0)
print(v in tt, tt.count(2), tt.index(2))
n: int | float | None = None
o: int | float | None = 0.0
print(n == o, o == 0, n in [o], [1, 2.0] == [1.0, 2], [ds] == [es])
a: int | float = 3
b: int | float = 3.0
print(a == b, a != b, a == 3.0, b == 3)
xb: list[bytes | bytearray] = [bytearray(b"a"), b"b"]
print(b"a" in xb, xb.count(bytearray(b"b")), xb == [b"a", bytearray(b"b")], b"c" in xb)
xf: list[bool | float] = [1.0, False]
print(True in xf, xf.count(0.0), xf == [True, 0.0], 0.5 in xf, xf.index(False))
