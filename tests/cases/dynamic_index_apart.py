# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An index that is a tuple or not, told apart by isinstance in __getitem__ and __setitem__: a method for each (Semantic.Apart), and
# a field that two classes of one family use for values of two types. What the program does is as it is written.
import traceback


class Flat(object):
    def __init__(self, w, h):
        self.width = w
        self.height = h
        self.data = [0.0] * (w * h)
        self.names = {}

    def __getitem__(self, at):
        x, y = at
        return self.data[y * self.width + x]

    def __setitem__(self, at, v):
        x, y = at
        self.data[y * self.width + x] = v

    def size(self):
        return self.width * self.height


class Rows(Flat):
    def __init__(self, w, h):
        self.width = w
        self.height = h
        self.data = {y: [0.0] * w for y in range(h)}

    def __getitem__(self, at):
        if isinstance(at, tuple):
            return self.data[at[1]][at[0]]
        else:
            return self.data[at]

    def __setitem__(self, at, v):
        if isinstance(at, tuple):
            self.data[at[1]][at[0]] = v
        else:
            self.data[at] = v


class Early:
    """No base, no else, `not`, a conditional expression, and code before and after the test."""

    def __init__(self):
        self.log = []
        self.cells = {}

    def __getitem__(self, key):
        self.log.append("get")
        what = "pair" if isinstance(key, tuple) else "one"
        self.log.append(what)
        if not isinstance(key, tuple):
            return "row " + str(key)
        a, b = key
        return a * 100 + b

    def __setitem__(self, key, v):
        self.log.append("set")
        if isinstance(key, tuple) and key[0] == 9:
            raise KeyError(key)
        elif isinstance(key, tuple):
            self.cells[key[0]] = v
        elif key == 7:
            raise ValueError("seven")
        else:
            self.cells[key] = v


class Below(Early):
    pass


class Gone:
    """Something goes through it by its index, with ints that no place of the program writes."""

    def __getitem__(self, i):
        if isinstance(i, tuple):
            return sum(i)
        if i > 3:
            raise IndexError(i)
        return i * i


class Unsure:
    """Its index is of either kind at one place."""

    def __getitem__(self, i):
        if isinstance(i, tuple):
            return len(i)
        return i


class Named:
    """Its method is called by its name too."""

    def __init__(self):
        self.held = {}

    def __getitem__(self, i):
        if isinstance(i, tuple):
            return i[0]
        return -i

    def __setitem__(self, i, v):
        if isinstance(i, tuple):
            self.held[i[0]] = v
        else:
            self.held[-i] = v


class Late(Flat):
    """A field of another type, set by a method and not at once."""

    def __init__(self):
        self.width = 1

    def fill(self):
        self.data = "text"

    def read(self):
        return self.data


said = []


def say(x, what):
    said.append(what)
    return x


def swap(m, i, j):
    m[i], m[j] = m[j], m[i]


def order(m):
    m[say(0, "index 1")], m[say(1, "index 2")] = say(m[1], "value 1"), say(m[0], "value 2")
    m[say(2, "index 3"), say(1, "index 4")] = say(5.5, "value 3")
    say(m, "object")[say(1, "index 5")] = say([8.0, 9.0, 10.0], "value 4")


def total(m, w, h):
    t = 0.0
    for y in range(h):
        for x in range(w):
            t = t * 0.5 + m[x, y]
    return t


def rows(m, h):
    return [[c * 2 for c in m[y]] for y in range(h)]


def change(m):
    m[1][0] += 3
    m[1, 1] += 4
    m[0][1:] = [6.0, 7.0]
    x, m[2, 0], (a, b) = 1, 2.5, (3, 4)
    return x + a + b


def either(u, flag):
    k = (1, 2) if flag else 5
    return u[k]


def maybe(e, there):
    r = e if there else None
    try:
        return r[1]
    except TypeError as ex:
        return str(ex)


def fails(f, *args):
    try:
        f(*args)
    except Exception as e:
        print(type(e).__name__, e, [t.name for t in traceback.extract_tb(e.__traceback__)][1:])


def bad_get(m):
    return m[5]


def bad_set(e):
    e[9, 1] = 2


def bad_seven(e):
    e[7] = 2


r = Rows(3, 2)
f = Flat(3, 2)
for y in range(2):
    for x in range(3):
        r[x, y] = x + y * 10.0
        f[x, y] = x - y * 10.0
swap(r, 0, 1)
order(r)
print(total(r, 3, 2), total(f, 3, 2), rows(r, 2), change(r), r.data, f.size(), r.size())
print(said)
top = r[0]
r[0], r[1] = r[1], top
print(r.data, len(f.data))
for e in (Early(), Below()):
    e[1] = "a"
    e[2, 3] = "b"
    print(e[4], e[5, 6], e.log, e.cells, maybe(e, True), maybe(e, False))
    fails(bad_set, e)
    fails(bad_seven, e)
fails(bad_get, r)
g = Gone()
print(list(g), g[1, 2, 3], g[3], sum(g), 4 in list(g))
print(either(Unsure(), True), either(Unsure(), False))
n = Named()
n[1] = "x"
n[2, 0] = "y"
print(n[3], n[4, 5], n.held, type(n).__name__)
late = Late()
fails(late.read)
late.fill()
print(late.read(), late.width)
