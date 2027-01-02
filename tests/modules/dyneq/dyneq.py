# snakehead: mode=python
"""== of a typed module's object and any other value in dynamic code: a typed __eq__ whose other is
`object` is asked about objects of its class only, and answers False for the rest, as
`isinstance(o, K) and ...` does in CPython."""

from typing import Any

from keys import K, Other, Sub


def f(a: Any, b: Any) -> None:
    print(a == b, b == a, a != b, b != a, a in [b], [a] == [b], [a].count(b))


for x in [3, 1.5, "x", None, [1], {"a": 1}, (1,), Other(), K(1), K(2), Sub(1)]:
    f(K(1), x)
