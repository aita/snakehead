# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Built-in functions given an iterable, a key or a value that raises; any() and all() stop at the
# first answer; iter(f, sentinel) ends at f's StopIteration
def bad(n):
    i = 0
    while i < n:
        yield i
        i += 1
    raise ValueError("bad")


class Er:
    def __bool__(self):
        raise ValueError("truth")


def boom(x):
    raise KeyError(x)


def strs():
    yield "a"
    raise ValueError("strs")


def tell(f):
    try:
        print(f())
    except Exception as e:
        print(type(e).__name__, e)


tell(lambda: sorted(bad(3), key=lambda x: -x))
tell(lambda: sorted([2, 1], key=boom))
tell(lambda: max(bad(3), key=lambda x: x))
tell(lambda: min(bad(0), default=4))
tell(lambda: max([3, 4], key=boom))
tell(lambda: sum(bad(2)))
tell(lambda: list(bad(2)))
tell(lambda: tuple(bad(2)))
tell(lambda: set(bad(2)))
tell(lambda: any([Er(), Er()]))
tell(lambda: all([1, Er()]))
tell(lambda: any(bad(1)))
tell(lambda: any(bad(2)))
tell(lambda: all(bad(1)))
tell(lambda: ",".join(strs()))
tell(lambda: any(iter(lambda: 1, 2)))
tell(lambda: all(iter(lambda: 0, 2)))
tell(lambda: any(3))
left = iter([0, 1, 2, 3])
print(any(left), list(left))
values = iter([1, 2])


def nxt():
    return next(values)


print(list(iter(nxt, 5)))
