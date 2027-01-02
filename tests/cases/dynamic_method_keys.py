# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Methods of built-in values, of objects and of classes compared, and as keys: by whose they are and their names."""


class A:
    def m(self):
        return 1

    def n(self):
        return 2


def of_class(c, d):
    print(
        c.m == c.m,
        c.m != c.n,
        c.m == d.m,
        {c.m: 1}.get(c.m),
        c.m in [c.n, c.m],
        len({c.m, c.n, c.m}),
    )


class B:
    def m(self):
        return 3


of_class(A, B)


def of_values(xs, ys, o, n):
    print(
        xs.append == xs.append,
        xs.append == ys.append,
        {xs.append: 1}.get(xs.append),
        {o.m: 2}.get(o.m),
    )
    print(
        n.bit_length == n.bit_length,
        (6).bit_length == n.bit_length,
        len({xs.append, ys.append, xs.append, xs.pop}),
    )


of_values([], [], A(), 5)
print(
    str.upper == str.upper, {str.upper: 3}.get(str.upper), {str.upper: 3}.get(str.lower)
)
