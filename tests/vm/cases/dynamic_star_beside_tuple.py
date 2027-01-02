# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A tuple beside a spread item stays a tuple, whatever its items are


def shown(*args, **kw):
    return [(type(a).__name__, a) for a in args], kw


def rest(n):
    return tuple(range(n))


xs = [1, 2]
print([*xs, (1, 2), ("a", 2.5), (), ([1], None)])
print((*xs, (1, 2), rest(2)), [(1, 2), *xs], [*(1, 2), (3, 4), *(5, 6)])
print(sorted({*xs, (1, 2)}, key=str), len({*xs, (1, 2), (1, 2)}))
print(shown(*xs, (1, 2), k=(3, 4)))
print(shown((1, 2), *(3, (4, 5)), *[(6, 7)]))
print(
    max(*[(1, 2)], (3, 4)),
    min((0, 1), *[(1, 2)]),
    [type(v) is tuple for v in [*xs, (1, 2), rest(3)]],
)
values = [*xs, (1, 2)]
print(
    values[2] == (1, 2),
    values[2] + (3,),
    isinstance(values[2], list),
    {values[2]: "key"},
)
