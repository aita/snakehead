# snakehead: mode=python
# What unpacking the wrong number of values says: only a list, a tuple and a dict tell how many they had.
from collections import deque


def two(values):
    try:
        a, b = values
        print(a, b)
    except (ValueError, TypeError) as e:
        print(type(e).__name__, e)


for values in ["abc", b"abc", [1, 2, 3], (1, 2, 3), {1: 1, 2: 2, 3: 3}, {1, 2, 3}, frozenset({1, 2, 3}), range(3), deque([1, 2, 3]),
               {1: 1, 2: 2, 3: 3}.keys(), {1: 1, 2: 2, 3: 3}.items(), iter([1, 2, 3]), "a", [1], {1}, range(1), "ab", 5, None]:
    two(values)
