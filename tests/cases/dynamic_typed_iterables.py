# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What dynamic code gives a typed function of the library that takes any iterable: its items, their types and its changes."""

import bisect
import math
import os


class Up:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        return iter([i + 0.5 for i in range(self.n)])


def tried(f, *a):
    try:
        return f(*a)
    except (TypeError, ValueError, OverflowError) as e:
        return type(e).__name__


xs = [0.1] * 10
print(
    tried(math.fsum, xs),
    tried(math.fsum, tuple(xs)),
    tried(math.fsum, Up(4)),
    tried(math.fsum, {1.5, 2.5}),
)
print(
    tried(math.fsum, [1, 2.5, True]),
    tried(math.fsum, []),
    tried(math.fsum, (x for x in xs)),
    tried(math.fsum, range(5)),
)
print(
    tried(math.fsum, [1.0, "a"]),
    tried(math.fsum, 5),
    tried(math.fsum, [10**400]),
    tried(math.fsum, [2**70, 1e10]),
)
print(math.fsum(xs + [1e100, 1.0, -1e100]), xs == [0.1] * 10)
big = [i * 0.1 for i in range(2000)]
print(math.fsum(big), math.fsum(big))
xs.append(3)
print(math.fsum(xs), xs[-1], type(xs[-1]).__name__)
print(math.gcd(*[12, 18]), math.dist([1, 2], [4.0, 6]), os.path.join(*["a", "b"]))
print(
    bisect.bisect([1, 3, 5], 3),
    os.path.commonprefix(["abc", "abd"]),
    os.path.commonpath(("/a/b", "/a/c")),
)
