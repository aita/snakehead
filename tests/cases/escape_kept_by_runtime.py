# SPDX-License-Identifier: MIT
# Objects that a __hash__, an __eq__, a __repr__ or a __str__ the runtime calls keeps: they outlive the
# function that made them.
KEPT: list["K"] = []
REPR: list["R"] = []
STR: list["T"] = []


class K:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        KEPT.append(self)
        return self.n % 2

    def __eq__(self, o: object) -> bool:
        KEPT.append(self)
        return isinstance(o, K) and o.n == self.n


class R:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        REPR.append(self)
        return f"R{self.n}"


class T:
    def __init__(self, n: int) -> None:
        self.n = n

    def __str__(self) -> str:
        STR.append(self)
        return f"T{self.n}"


def use(how: int, n: int, s: set[K], d: dict[K, int], fs: frozenset[K], xs: list[K]) -> str:
    if how == 0: return str(K(n) in s)
    if how == 1: return str(K(n) not in s)
    if how == 2: return str(K(n) in d)
    if how == 3: return str(K(n) in fs)
    if how == 4: return str(K(n) in xs)
    if how == 5: return str(R(n))
    if how == 6: return f"{R(n)}"
    if how == 7: return "%s" % R(n)
    if how == 8: return format(R(n))
    if how == 9:
        print(R(n))
        return ""
    if how == 10: return f"{T(n)}"
    if how == 11: return format(T(n))
    if how == 12: return f"{R(n)!r}"
    if how == 13: return "{}".format(R(n))
    if how == 14: return str(d.get(K(n), 5))
    if how == 15: return str(xs.count(K(n)))
    if how == 16: return str([R(n)])
    if how == 17: return str(hash(K(n)))
    if how == 18: return str({K(n): 1, K(n + 1): 2}.pop(K(n)))
    if how == 19: return str(s & {K(n)} == s)
    if how == 21:
        r = R(n)
        print("a", r, sep=str(T(n)))
        return repr(r)
    if how == 22: return str((R(n), 1))
    return ""


def burn(n: int) -> int:
    k = R(n * 1000)
    return k.n if n == 0 else burn(n - 1) + k.n


def main() -> None:
    for how in range(23):
        s, d, fs, xs = {K(1), K(2)}, {K(1): 1, K(4): 2}, frozenset([K(3)]), [K(5), K(6)]
        KEPT.clear()
        print(how, use(how, how, s, d, fs, xs))
        burn(20)
        print([k.n for k in KEPT], [r.n for r in REPR], [t.n for t in STR])
        REPR.clear()
        STR.clear()


main()
