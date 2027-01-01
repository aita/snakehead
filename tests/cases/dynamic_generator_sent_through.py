# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What x.send, held as a value, sends to generators of values of one type, and through a `yield from`."""


def lists():
    a = yield [1]
    b = yield [2, len(a)]
    yield [b, 3]
    return "z"


def words():
    x = yield "a"
    y = yield "b"
    print(x, y)


def whole():
    r = yield from lists()
    print(r)


def run(x, *vs):
    s = x.send
    out = [s(None)]
    try:
        for v in vs:
            out.append(s(v))
    except StopIteration as e:
        out.append(("end", e.value))
    except TypeError as e:
        out.append(str(e))
    print(out)


run(lists(), "xyz", 5, 6)
run(lists(), 7)
run(words(), 1, 2)
run(whole(), "xyz", 5, 6)
w = words()
t = w.send
try:
    t(3)
except TypeError as e:
    print(e)
print(t(None), t([4]))
