"""index(), count(), remove() and `in` of a list whose elements are lists, dicts or tuples of them,
and int()'s message for a long text."""


def nested() -> None:
    # (index() and remove() of these did not compile in C++)
    xs = [["a"], ["b"], ["b", "c"]]
    print(xs.index(["b"]), xs.count(["b"]), ["b", "c"] in xs)
    xs.remove(["b"])
    print(xs)
    ds = [{"a": 1}, {"b": 2}]
    print(ds.index({"b": 2}))
    ds.remove({"a": 1})
    print(ds)
    ts = [(1, [2]), (3, [4])]
    print(ts.index((3, [4])))
    try:
        xs.remove(["z"])
    except ValueError as e:
        print(e)


def long_text() -> None:
    # int()'s message holds the first 200 characters of the text's repr
    try:
        print(int("é" * 300))
    except ValueError as e:
        print(len(str(e)), e)


nested()
long_text()
