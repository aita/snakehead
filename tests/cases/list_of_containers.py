"""Lists of lists, dicts, sets, tuples of them and optionals: `in`, index(), count() and remove()
compare the elements item by item."""
class K:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, o: object) -> bool:
        return isinstance(o, K) and o.v == self.v

    def __hash__(self) -> int:
        return self.v


a = [[1], [2, 3], [1]]
print([1] in a, [9] in a, [9] not in a, a.index([2, 3]), a.count([1]))
a.remove([1])
print(a)
d = [{"a": 1}, {"b": 2}]
print({"b": 2} in d, d.index({"b": 2}), d.count({}))
d.remove({"a": 1})
print(d)
s = [{1, 2}, {3}]
print({3} in s, s.index({3}), s.count({2, 1}))
s.remove({3})
print(len(s))
t = [(1, "a"), (2, "b")]
print((2, "b") in t, t.index((2, "b")), t.count((1, "a")))
t.remove((1, "a"))
print(t)
o: list[list[int] | None] = [None, [1], None]
print(None in o, [1] in o, o.index([1]), o.count(None))
o.remove(None)
print(o)
n = [[[1]], [[2], []]]
print([[2], []] in n, n.index([[1]]))
k = [[K(1)], [K(2)]]
print([K(2)] in k, k.index([K(2)]), k.count([K(1)]))
f = [[1.5], [2.5]]
print([1.5] in f)
tt = ([1], [2])
print([2] in tt)
dd = {"x": [1]}
print([1] in dd.values(), ("x", [1]) in dd.items())


def among(*xs: list[int]) -> bool:
    return [1] in xs


class N:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, o: object) -> bool:
        print("eq", self.v)
        return isinstance(o, N) and o.v == self.v


tl = [(1, [2]), (3, [4])]
print((3, [4]) in tl, tl.index((3, [4])))
print(among([2], [1]), among())
kk = [[N(1), N(2)], [N(3)]]
print([N(3)] in kk, kk.count([N(1), N(2)]))
b = [[True], [False]]
print([False] in b)
u: list[list[int] | str] = ["a", [1]]
print(len(u))
fz = [frozenset({1}), frozenset({2, 3})]
print(frozenset({3, 2}) in fz)
x = [[1, 2]]
print([1, 2] not in x, [i for i in [[1], [2]] if i in [[2]]])
try:
    x.remove([5])
except ValueError as e:
    print(e)
try:
    x.index([5])
except ValueError as e:
    print(e)



uv: list[int | list[int]] = [1, [2]]
print(uv[1] in uv, uv.index(uv[1]), uv.count(uv[0]))
ux: int | list[int] = [2]
print(ux in uv)
ux = 5
print(ux in uv, ux not in uv)
uw: list[str | dict[str, int] | None] = ["a", {"b": 1}, None]
print(uw[1] in uw, uw.index(uw[2]), uw.count(uw[0]))
uv.remove(uv[1])
print(len(uv))
one = K(1)
uk: list[K | int] = [one, 3, K(1)]
print(uk[0] in uk, uk.index(uk[2]), uk.count(uk[1]))
ut: list[tuple[int, int | list[int]]] = [(1, 2), (3, [4])]
print(ut[1] in ut, ut.index(ut[1]))
