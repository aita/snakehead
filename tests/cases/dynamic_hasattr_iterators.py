# SPDX-License-Identifier: MIT
# snakehead: dynamic


def g():
    yield 1


class A:
    def __getitem__(self, i):
        return [1, 2][i]


xs = [
    map(str, [1]),
    filter(None, [1]),
    zip([1], [2]),
    enumerate([1]),
    reversed([1]),
    reversed(range(3)),
    iter([1]),
    iter("a"),
    iter((1,)),
    iter({1: 2}),
    iter({1}),
    iter(range(3)),
    iter(b"a"),
    g(),
    (x for x in [1]),
    iter(A()),
    reversed({1: 2}),
]
for x in xs:
    print(
        hasattr(x, "__next__"),
        hasattr(x, "__iter__"),
        hasattr(x, "__len__"),
        hasattr(x, "send"),
        hasattr(x, "zz"),
    )
