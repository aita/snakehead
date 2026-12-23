# SPDX-License-Identifier: MIT
# str() and repr() of exceptions whose arguments are dicts and lists.
def t(n: int) -> None:
    if n == 0:
        raise ValueError({"a": 1})
    if n == 1:
        raise KeyError({"k": None})
    if n == 2:
        raise ValueError([1, 2], "x")
    if n == 3:
        raise ValueError({"k": [1, {"z": None}]}, 1.5, True)
    if n == 4:
        raise KeyError([None, 2.5])
    if n == 5:
        raise ValueError([])
    if n == 6:
        raise OSError("nope")


for i in range(7):
    try:
        t(i)
    except (ValueError, KeyError, OSError) as e:
        print(i, e, repr(e))
