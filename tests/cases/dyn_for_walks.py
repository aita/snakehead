# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A for loop over a value of unknown type: a list as it is at each step, a tuple, and every other kind of iterable
class Steps:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        print("iter")
        return self

    def __next__(self):
        if self.n == 0:
            raise StopIteration
        if self.n < 0:
            raise ValueError("below")
        self.n -= 1
        return self.n


class Items:
    def __getitem__(self, i):
        if i > 2:
            raise IndexError(i)
        return i * i


def gen(n):
    for i in range(n):
        yield i
    return


def walk(v):
    out = []
    for x in v:
        out.append(x)
    else:
        out.append("end")
    return out


def tries(v):
    try:
        print(walk(v))
    except (TypeError, ValueError, RuntimeError) as e:
        print(type(e).__name__, e)


def grows(xs):
    n = 0
    for x in xs:
        n += 1
        if n < 5:
            xs.append(x)
        if n == 6:
            xs.clear()
    xs.append(1)
    return n, xs


def shrinks(xs):
    seen = []
    for x in xs:
        seen.append(x)
        xs.pop(0)
    return seen, xs


def changes(d):
    for k in d:
        d[k + 1] = 0


def rebinds(v):
    for x in v:
        v = None
        print(x, v, end=" ")
    print()


def left(v):
    for x in v:
        for y in v:
            if y == x:
                break
        else:
            return "no"
        if x == 2:
            return x, y
    return None


def yields(v):
    for x in v:
        for y in v:
            yield x, y


def lazily(v):
    for x in v:
        s = 0
        for y in v:
            s = s + y
        yield x + s


kinds = [[1, 2, 3], (1, 2), "ab", b"ab", {1: 2}, {5}, {1: 2}.items(), range(3), gen(2), Steps(2), Steps(-1), Items(),
         iter([1, 2]), [], (), None, 5, reversed([1, 2]), enumerate("a"), [[1], (2,), None]]
for v in kinds:
    tries(v)
print(grows([1, 2]), shrinks([1, 2, 3, 4, 5]))
for d in ({1: 1}, {1, 2}):
    try:
        changes(d)
    except (RuntimeError, TypeError) as e:
        print(type(e).__name__, e)
rebinds([1, 2])
rebinds((3, 4))
print(left([1, 2, 3]), left((4, 5)), left([]))
print(list(yields([1, 2])), list(yields((3,))), list(lazily([1, 2])))
it = iter([1, 2, 3, 4])
for x in it:
    if x == 2:
        break
print(walk(it))
