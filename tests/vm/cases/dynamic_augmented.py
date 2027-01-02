# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""x.f += v and x[k] += v: the object changed in place where it is a list, x and k evaluated once."""


class O:
    total = 0

    def __init__(self):
        self.xs = [1]
        self.d = {"k": [1], "n": 1}
        self.n = 2
        self.s = "a"

    def grow(self):
        self.xs += (4,)
        self.n += 1
        self.n *= 3
        self.s += "b"
        self.late = [0]
        self.late += [1]


def say(x, name):
    print("eval", name)
    return x


def main():
    o = O()
    y = o.xs
    o.xs += [2]
    print(y, o.xs, y is o.xs)
    z = o.d["k"]
    o.d["k"] += (3,)
    print(z, o.d)
    o.grow()
    print(y, o.n, o.s, o.late)
    say(o, "o").n += 1
    say(o.d, "d")[say("n", "k")] += say(5, "v")
    say(o.d, "d")[say("n", "k")] -= 1
    print(o.n, o.d["n"])
    t = [1, 2, 3]
    t[0] += 1
    t[-1] -= 1
    t[1] **= 3
    print(t)
    t[0:2] += [9]
    print(t)
    rows = [[0] * 2 for _ in range(2)]
    first = rows[0]
    rows[0] += [7]
    rows[1][0] += 5
    print(rows, first)
    try:
        o.d["missing"] += 1
    except KeyError as e:
        print("KeyError", e)
    try:
        o.missing += 1
    except AttributeError as e:
        print(e)
    try:
        o.s += 1
    except TypeError as e:
        print(e, o.s)


main()
