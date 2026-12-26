# SPDX-License-Identifier: MIT
# snakehead: dynamic
# What makes a list of a value of unknown type takes its iterator, then asks for its length, where CPython does
class L:
    def __init__(self, n):
        self.n = n

    def __len__(self):
        print("len")
        if self.n < 0:
            raise ValueError("no")
        return self.n

    def __iter__(self):
        print("iter")
        return iter([2, 1])


class Odd:
    def __len__(self):
        print("len")
        raise TypeError("not told")

    def __iter__(self):
        print("iter")
        return iter([2, 1])


def star(*a):
    return a


def f(x, k):
    if k == 0:
        return list(x)
    if k == 1:
        return sorted(x)
    if k == 2:
        return tuple(x)
    if k == 3:
        return sorted(set(x))
    if k == 4:
        ys = [0]
        ys.extend(x)
        return ys
    if k == 5:
        a, *b = x
        return a, b
    if k == 6:
        ys = [0]
        ys += x
        return ys
    if k == 7:
        return sum(x), max(x)
    if k == 8:
        return [*x, 5]
    if k == 9:
        return (*x, 5)
    if k == 10:
        ys = [0, 1]
        ys[1:] = x
        return ys
    if k == 11:
        return dict.fromkeys(x)
    if k == 12:
        return list(enumerate(x))
    if k == 13:
        return list(zip(x, x))
    if k == 14:
        return list(map(str, x))
    if k == 15:
        return frozenset(x) == {1, 2}
    if k == 16:
        return star(*x)
    if k == 17:
        return "".join(str(i) for i in x)
    if k == 18:
        return bytes(x), bytearray(x)
    if k == 19:
        return star(0, *x)
    if k == 20:
        b = bytearray()
        b.extend(x)
        return b
    return list(reversed(list(x)))


for o in [L(2), L(-1), Odd(), [3, 4], "ab", 5]:
    for k in range(22):
        if o == 5 and k in (8, 9, 10, 16, 19):
            continue  # (the error's words differ)
        print("--", k)
        try:
            print(f(o, k))
        except (ValueError, TypeError) as e:
            print(type(e).__name__, e)
