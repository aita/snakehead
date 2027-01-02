# snakehead: mode=python
"""An __eq__ that raises inside ==, in, index, count, remove, < and a set's or dict's lookup of dynamic code
ends that operation there; and values nested deeper than the stack holds end in a RecursionError."""


class E:
    def __init__(self, n):
        self.n = n

    def __eq__(self, other):
        raise KeyError("eq")

    def __hash__(self):
        return 1


def nest(n: int, make):
    x = make(None)
    for i in range(n):
        x = make(x)
    return x


def tuple_nest(n: int):
    x = ()
    for _ in range(n):
        x = (x,)
    return x


def tried(f):
    try:
        return f()
    except (RecursionError, KeyError, ValueError) as e:
        return type(e).__name__


def idx(t, e):
    return t.index(e)


def main():
    a = [E(1), 2]
    e = E(2)
    print(
        tried(lambda: a.index(e)),
        tried(lambda: a.count(e)),
        tried(lambda: a.remove(e)),
        tried(lambda: e in a),
        tried(lambda: idx((E(1), 2), e)),
    )
    print(
        tried(lambda: [E(1)] < [e]),
        tried(lambda: {E(1), e}),
        tried(lambda: iter(a) and e in iter(a)),
        tried(lambda: {E(1): 1}[e]),
    )
    print(len(a), tried(lambda: [E(1)] == [e]))
    print(tried(lambda: nest(150, lambda x: [x]) < nest(150, lambda x: [x])))
    # (CPython's walk of these needs less of the stack)
    deep = tuple_nest(80000)
    in_set, in_dict = tried(lambda: len({deep})), tried(lambda: len({deep: 1}))
    print(
        in_set == 1 or in_set == "RecursionError",
        in_dict == 1 or in_dict == "RecursionError",
    )


main()
