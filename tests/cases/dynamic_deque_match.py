# snakehead: mode=python
"""A sequence pattern matches a deque and a range, no str, bytes or set."""
from collections import deque
def m(x):
    match x:
        case []: return "empty"
        case [a, b]: return a, b
        case [1, *r, 9]: return "r", r
        case {"k": v}: return v
        case [a, *_]: return "a", a
        case _: return "no"
for x in [deque(), deque([1, 2]), deque([1, 5, 6, 9]), range(4), range(2), (1, 2, 9), [3, 4, 5], "ab", b"ab", {1, 2}, {"k": 3}, deque("xyz"), None, 5]: print(m(x))
