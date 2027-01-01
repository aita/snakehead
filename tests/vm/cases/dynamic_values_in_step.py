# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What a set or a dict is filled from gives its values one at a time: what comes after an error does not run
log = []
indices = [3, 1, "a"]


def gen(xs):
    return ["any", gen_(xs)][1]


def fails(n):
    return ["any", fails_(n)][1]


def gen_(xs):
    for x in xs:
        log.append(x)
        yield x
    log.append("end")


def t(f, *a):
    try:
        r = f(*a)
        print(sorted(r, key=str) if isinstance(r, set) else r, log)
    except Exception as e:
        print(type(e).__name__, e, log)
    log.clear()


def up(xs):
    s = {100}
    try:
        s.update(gen(xs))
    except TypeError as e:
        print("update", e)
    return s


def fails_(n):
    for i in range(n):
        yield i
    raise ValueError("stop here")


def up2(n):
    s = set()
    try:
        s.update(fails(n))
    except ValueError as e:
        print("update", e)
    return s


def ext(xs, how):
    r = [0]
    try:
        if how == 0:
            r.extend(gen(xs))
        elif how == 1:
            r.extend(fails(3))
        elif how == 2:
            r += fails(2)
        else:
            r[:0] = fails(2)
    except (TypeError, ValueError) as e:
        print("extend", e)
    return r


def dup(xs):
    d = {"z": 0}
    try:
        d.update(gen(xs))
    except (TypeError, ValueError) as e:
        print("update", type(e).__name__, e)
    return d


def sets(xs, how):
    s = {1, 2, 3}
    try:
        if how == 0:
            return s.union(gen(xs))
        if how == 1:
            return s.intersection(gen(xs))
        if how == 2:
            return s.difference(gen(xs))
        if how == 3:
            s.difference_update(gen(xs))
        if how == 4:
            s.intersection_update(gen(xs))
        if how == 5:
            s.symmetric_difference_update(gen(xs))
        if how == 6:
            return s.isdisjoint(gen(xs))
        if how == 7:
            return s.issubset(gen(xs))
        if how == 8:
            return s.issuperset(gen(xs))
    except TypeError as e:
        print("sets", e)
    return s


def g(x):
    log.append(x)
    return x


class K:
    def __init__(self, n):
        self.n = n

    def __hash__(self):
        log.append("hash")
        return self.n

    def __eq__(self, o):
        log.append("eq")
        return self.n == o.n


class Flag:
    def __init__(self):
        self.on = True


def late(x, v):
    x.late = v
    return x.late


class Late(Flag):
    def __init__(self, k):
        if k:
            self.late = 1


class It:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        return iter([])


def weigh(q):
    for i in range(2000):
        s = "x" * 2000 + str(i)
    return len(s) + (q.n if isinstance(q, It) else 100)


def main():
    print(
        min(
            gen([1, 2]),
            It(9),
            It(8),
            It(7),
            It(6),
            It(5),
            It(4),
            It(3),
            It(2),
            It(1),
            key=weigh,
        ).n
    )
    t(lambda xs: {g(x) for x in xs}, [1, [], 3])
    t(lambda xs: set(g(x) for x in xs), [1, [], 3])
    t(lambda xs: {g(x): g(1) for x in xs}, [1, [], 3])
    t(lambda xs: len({K(x) for x in xs}), [1, 2, 1])
    t(lambda xs: len(set(K(g(x)) for x in xs if x)), [1, 0, 1])
    t(lambda xs: tuple(g(x) for x in xs), [1, [], 3])
    t(lambda xs: {(x, y) for x in xs for y in {x, 1}}, [1, 2])
    t(lambda xs: {x: {y for y in range(x)} for x in xs}, [1, 2])
    t(lambda xs: dict((g(x), g(1)) for x in xs), [1, [], 3])
    t(lambda xs: dict((x, g(x)) for x in xs if x), [2, 0, 1])
    t(
        lambda xs: [
            2 in gen(xs),
            7 not in gen(xs),
            max(gen(xs), key=lambda x: -x),
            min(gen(xs)),
            sum(gen(xs), 0.5),
        ],
        [1, 2, 3],
    )
    t(
        lambda xs: [
            indices[1:],
            indices[:-1] + indices[5:],
            indices[:2] + [None],
            tuple(indices)[1:] + (4,),
        ],
        [],
    )
    for k in [0, 1]:
        x = Late(k)
        t(late, x, "a")
        t(late, x, 2)
    for how in range(4):
        t(ext, [1, 2], how)
    t(dup, [("a", 1), ("b", 2)])
    t(dup, [("a", 1), 5, ("b", 2)])
    t(dup, [("a", 1), ([], 5), ("b", 2)])
    t(dup, [("a", 1), (1, 2, 3), ("b", 2)])
    t(lambda xs: dict(gen(xs)), [("a", 1), 5, ("b", 2)])
    t(lambda xs: sum(gen(xs)), [1, "a", 3])
    t(lambda xs: min(gen(xs)), [1, "a", 3])
    t(lambda xs: max(gen(xs)), [1, "a", 3])
    t(lambda xs: any(gen(xs)), [0, 1, 3])
    t(lambda xs: all(gen(xs)), [1, 0, 3])
    t(lambda xs: "".join(gen(xs)), ["a", 1, "b"])
    t(lambda xs: sorted(gen(xs)), [1, "a", 3])
    t(lambda xs: list(enumerate(gen(xs))), [1, 2])
    t(lambda xs: list(zip([1], gen(xs))), [1, 2, 3])
    t(lambda xs: list(zip(gen(xs), [1])), [1, 2, 3])
    t(lambda xs: list(map(int, gen(xs))), ["1", "x", "3"])
    for how in range(9):
        t(sets, [1, [], 3], how)
        t(sets, [1, 9, 3], how)
    t(lambda xs: set(gen(xs)), [1, 2, 1, 3])
    t(lambda xs: set(gen(xs)), [1, [], 3])
    t(up, [1, 2, [], 4])
    t(up2, 3)
    t(set, range(5))
    t(set, "hello")
    t(lambda xs: tuple(gen(xs)), [1, [], 3])
    t(set, 5)
    t(lambda xs: frozenset(gen(xs)) == frozenset(xs), [1, 2])


main()
