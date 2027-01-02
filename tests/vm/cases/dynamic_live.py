# snakehead: mode=python
"""Built-ins that walk what the program changes on the way: a step at a time, as CPython walks it."""


def f_rev_list(xs):
    for x in reversed(xs):
        print(x)
        if len(xs) > 1:
            xs.pop()
            xs[0] = 9
    r = reversed(xs)
    xs.append(5)
    print(list(r))


f_rev_list([1, 2, 3, 4])


def f_rev_dict(d):
    try:
        for k in reversed(d):
            d[k + 10] = 1
    except RuntimeError as e:
        print(e)
    for k, v in reversed(d.items()):
        d[1] = 7
        print(k, v)


f_rev_dict({1: 1, 2: 2})


def f_enum_zip(xs, d):
    for i, x in enumerate(xs):
        if i < 3:
            xs.append(x + 10)
        print(i, x)
    for x, y in zip(xs, xs):
        if len(xs) > 3:
            xs.pop()
        print(x, y)
    try:
        for i, k in enumerate(d):
            d[i + 50] = 1
    except RuntimeError as e:
        print(e)
    try:
        for a, b in zip(d, d.items()):
            d.clear()
    except RuntimeError as e:
        print(e)


f_enum_zip([1, 2], {1: 1})


def grow_comp(xs, x):
    if len(xs) < 5:
        xs.append(x)
    return x


def f_comp(xs, d):
    print([grow_comp(xs, x) for x in xs], xs)
    try:
        print({k: d.pop(k) for k in d})
    except RuntimeError as e:
        print(e)


f_comp([1, 2], {1: 1, 2: 2})


def f_sort_key(xs):
    def key(x):
        xs.append(0)
        return -x

    print(sorted(xs, key=key), xs)
    ys = [3, 1, 2]

    def k2(y):
        print(len(ys))
        return y

    ys.sort(key=k2)
    print(ys)
    zs = [3, 1]

    def k3(y):
        zs.append(y)
        return y

    try:
        zs.sort(key=k3)
    except ValueError as e:
        print(e)
    print(zs)


f_sort_key([1, 2, 3])


def f_minmax(xs):
    def key(x):
        if len(xs) < 5:
            xs.append(x + 1)
        return x

    print(max(xs, key=key), xs)
    ys = [1, 2]

    def k2(x):
        if len(ys) < 4:
            ys.append(0)
        return x

    print(min(ys, key=k2), ys)


f_minmax([1, 2])


def f_genexp(xs):
    def grow(x):
        if len(xs) < 5:
            xs.append(x)
        return x

    print(sum(grow(x) for x in xs), xs)
    ys = [1]
    g = (y for y in ys)
    ys.append(2)
    print(list(g))
    zs = [1, 2]
    zs.extend(z for z in zs if len(zs) < 6)
    print(zs)
    zs += zs
    print(len(zs))


f_genexp([1, 2])


class E:
    def __init__(self, xs):
        self.xs = xs

    def __eq__(self, o):
        self.xs.clear()
        return False

    def __hash__(self):
        return 1


def f_eqs():
    xs = [1, 2, 3]
    e = E(xs)
    xs.insert(0, e)
    print(5 in xs, xs)
    xs.extend([e, 1, 2])
    try:
        print(xs.index(2))
    except ValueError as x:
        print(x)
    xs.extend([e, 2, 2])
    print(xs.count(2), len(xs))
    xs.extend([e, 2])
    try:
        xs.remove(2)
    except ValueError as x:
        print(x)
    print(len(xs))


f_eqs()


class Seq:
    def __len__(self):
        print("len")
        return 3

    def __getitem__(self, i):
        print("get", i)
        if i > 5:
            raise IndexError(i)
        return i * 2


class Eq:
    def __init__(self, xs):
        self.xs = xs

    def __eq__(self, o):
        self.xs.clear()
        return True


class Add:
    def __init__(self, xs):
        self.xs = xs

    def __radd__(self, o):
        self.xs.append(o)
        return o + 1


def f_rev2():
    for x in reversed(Seq()):
        print(x)
        if x == 2:
            break
    r = reversed([1, 2, 3])
    print(next(r), list(r), next(r, "end"))
    print(list(reversed("abc")), list(reversed((1, 2))), list(reversed(range(3))), list(reversed([])))
    print(list(reversed({})), list(reversed({1: 2, "a": 3}.values())), list(reversed({"k": 1}.items())))
    xs = []
    xs.extend([1, 2, Eq(xs), 3])
    xs.remove(3)
    print(xs)
    xs.extend([Eq(xs), 3])
    print(xs.count(3), xs)
    ys = [1, 2]
    ys.append(Add(ys))
    print(sum(ys), len(ys))
    try:
        print(min([]))
    except ValueError as e:
        print(e)
    print(min([], default=4), max(3, 1, key=lambda x: -x), min({3: 1, 2: 5}), max({3: 1, 2: 5}.values()))
    d = {1: 1, 2: 2}
    try:
        max(d, key=lambda k: d.pop(k))
    except RuntimeError as e:
        print(e)
    try:
        sum([1, "a"])
    except TypeError as e:
        print(e)
    for d in ({"a": 1}, {1: 1}):
        for k in d:
            a, b = d.popitem()
            d[a] = b
        print(d, d.popitem(), d)
    try:
        reversed({1, 2})
    except TypeError as e:
        print(e)
    try:
        reversed(5)
    except TypeError as e:
        print(e)
    zs = [1]
    zs.extend(zs)
    zs.extend({5: 6})
    zs.extend("ab")
    try:
        zs.extend(1 // (2 - x) for x in [1, 2, 3])
    except ZeroDivisionError as e:
        print(e, zs)


f_rev2()
