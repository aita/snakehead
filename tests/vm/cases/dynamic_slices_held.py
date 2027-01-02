# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Slices of lists and tuples of dynamic code by every kind of bound and step, and append, pop and insert of a list held as values."""


def get(xs, a, b, k):
    try:
        return xs[a:b:k]
    except (ValueError, TypeError) as e:
        return type(e).__name__, str(e)


def put(xs, a, b, k, v):
    try:
        xs[a:b:k] = v
    except (ValueError, TypeError) as e:
        return xs, type(e).__name__, str(e)
    return xs


class At:
    def __index__(self):
        return 1


for xs in [[1, "b", 3.5, None], (1, 2, 3), [], "abcd"]:
    for a in [None, 0, 1, -1, 9, 2**70, True, At()]:
        print([get(xs, a, b, k) for b in [None, 2, -9] for k in [None, 1, -1, 2, -2**70, 0, 1.5]])
for v in [[7], [], [7, 8, 9], (1, 2), "xy", {5: 6}]:
    for a, b, k in [(None, None, None), (1, 2, None), (1, 1, None), (3, 0, -1), (None, None, 2), (0, 9, 0), (-1, 2**70, 1), (True, At(), None)]:
        print(put([1, 2, 3, 4], a, b, k, v))
same = [1, 2, 3, 4]
same[1:3] = same
same[::-1] = same
same[:3] = same[2::-1]
print(same)


def held(xs):
    push, take, into = xs.append, xs.pop, xs.insert
    out = []
    for args in [(1,), (2.5,), ("s",)]:
        out.append(push(*args))
    push(9)
    into(0, "first")
    into(-1, "before last")
    into(100, "end")
    into(True, "one")
    out += [take(), take(0), take(-1), take(1)]
    for f in [lambda: take(50), lambda: take("x"), lambda: take(1, 2), lambda: push(), lambda: into(1), lambda: into("a", 1), lambda: push(x=1), lambda: take(-50)]:
        try:
            out.append(f())
        except (IndexError, TypeError) as e:
            out.append(str(e))
    while xs:
        take()
    try:
        take()
    except IndexError as e:
        out.append(str(e))
    return out, xs, push == xs.append, push.__name__


print(held([0]))
