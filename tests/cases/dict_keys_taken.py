"""A dict where its keys are taken at once: sorted(d), list(d), tuple(d), set(d), min(d), max(d)."""


def main() -> None:
    d: dict[str, int] = {"b": 1, "a": 2, "c": 0}
    print(sorted(d), sorted(d, reverse=True), sorted(d, key=lambda k: d[k]))
    print(list(d), tuple(d), sorted(set(d)), min(d), max(d))
    ks = list(d)
    d["z"] = 9
    print(ks, list(d))   # a snapshot: the key added after it is not in it
    e: dict[int, float] = {3: 0.5, 1: 1.5}
    print(sorted(e), max(e), list(e))
    empty: dict[int, int] = {}
    print(list(empty), sorted(empty))


main()
