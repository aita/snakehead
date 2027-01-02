# snakehead: mode=python
"""object() is equal to itself only, in every place that compares."""


def f():
    a = object()
    b = object()
    print(object() == object(), object() != object())
    print(a == b, a != b, a == a, a != a, a is b)
    print(
        a in [b],
        a in [b, a],
        [a] == [b],
        [a] == [a],
        (a, 1) == (b, 1),
        [b, a].index(a),
        [a, b, a].count(a),
    )
    print(
        {a: 1}.get(b),
        {a: 1}[a],
        a in {b: 1},
        len({a, b, a}),
        {a} == {b},
        a in {b},
        {a: 1} == {b: 1},
        {1: a} == {1: b},
    )
    d = {a: "a", b: "b"}
    d[a] = "A"
    print(d[a], d[b], len(d))
    s = {a}
    s.discard(b)
    print(len(s), len(s | {b}), len(s & {b}))
    print(
        ValueError("x") == ValueError("x"), iter([1]) == iter([1])
    )


f()
