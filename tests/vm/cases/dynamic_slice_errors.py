# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What has no slices says so before its bounds are looked at, or asked for an __index__


class Plain:
    pass


class Index:
    def __index__(self):
        print("asked")
        return 1


def get(x, a, b, s):
    return x[a:b:s]


def put(x, a, b, s):
    x[a:b:s] = bytearray([7])
    return x


def cut(x, a, b, s):
    del x[a:b:s]
    return x


BOUNDS = [
    (None, None, None),
    (None, None, 0),
    ("a", 1, 0),
    (1, "b", 1),
    (0, 2, "s"),
    (Index(), None, None),
    (Index(), Index(), 0),
]
for x in [
    5,
    2**70,
    None,
    1.5,
    True,
    {1, 2},
    Plain(),
    (1, 2, 3),
    "abc",
    b"abc",
    bytearray(b"abc"),
    [1, 2, 3],
    range(5),
]:
    for a, b, s in BOUNDS:
        for f in (get, put, cut):
            y = x[:] if isinstance(x, (list, bytearray)) else x
            try:
                r = f(y, a, b, s)
                print(
                    type(x).__name__,
                    f.__name__,
                    type(r).__name__ if isinstance(r, Plain) else r,
                )
            except (TypeError, ValueError) as e:
                print(type(x).__name__, f.__name__, type(e).__name__, e)
