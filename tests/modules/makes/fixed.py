# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What make() of snakehead.types makes takes values of its type alone, which CPython's containers do not know."""
from collections import deque

import lib
from snakehead.types import make


def tried(f):
    try:
        f()
        return "taken"
    except TypeError as e:
        return f"TypeError: {e}"


def main():
    xs = make(list[float], [1])
    print(tried(lambda: xs.append("a")), xs)
    rows = make(list[list[int]], [[1]])
    print(tried(lambda: rows[0].append("a")), rows)
    q = make(deque[int], [1])
    print(tried(lambda: q.append("a")), tried(lambda: q.appendleft(None)), q)
    d = make(dict[str, list[int]], {"a": [1]})
    print(tried(lambda: d["a"].append("x")), d)
    print(make(lib.Box[float], 1).v)
    zs = make(list[int], [1], fixed_type=False)
    print(tried(lambda: zs.append("a")), zs)


if __name__ == "__main__":
    main()
