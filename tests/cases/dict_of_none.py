def first(d: dict[str, None]) -> None:
    print(len(d), "a" in d)
    for k, v in d.items():
        print(k, v)
    e = d.copy()
    e["z"] = None
    print(len(e), sorted(e), len(e | d))
    e.update(d)
    e.setdefault("q", None)
    e.pop("q")
    print(len(e), e.popitem()[0])
    for v in e.values():
        print(v)


def main() -> None:
    first({"a": None, "b": None})
    first({})
    k: dict[int, None] = {}
    k[3] = None
    print(len(k), list(k))


main()
