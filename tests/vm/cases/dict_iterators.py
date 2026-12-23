"""iter() and reversed() of a dict's views: the size and the end each step compares are those
when the iterator was made, not those at its first next()."""


def attempt(name: str, how: int) -> None:
    d = {"a": 1, "b": 2}
    keys = iter(d.keys())
    values = iter(d.values())
    items = iter(d.items())
    back = reversed(d.keys())
    if how == 0:
        d["c"] = 3
    elif how == 1:
        del d["a"]
    else:
        del d["a"]
        d["z"] = 26
    try:
        print(name, next(back))
    except RuntimeError as e:
        print(name, "reversed", e)
    try:
        print(name, next(keys), next(values), next(items))
    except RuntimeError as e:
        print(name, "RuntimeError", e)


def main() -> None:
    attempt("added", 0)
    attempt("deleted", 1)
    attempt("same size", 2)
    d = {1: "x", 2: "y"}
    print(list(iter(d.items())), list(reversed(d.values())), [k for k in reversed(d.keys())])
    e: dict[str, int] = {}
    print(list(iter(e.keys())), list(reversed(e.keys())))


main()
