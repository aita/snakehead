from collections.abc import Iterator


class Seen:
    def __init__(self) -> None:
        self.names: dict[str, None] = {}
        self.last: None = None

    def add(self, n: str) -> None:
        self.names[n] = None

    def __iter__(self) -> Iterator[str]:
        return iter(list(self.names))


def nothing(x: dict[int, None], k: int) -> None:
    return x[k]


def main() -> None:
    s = Seen()
    for n in ["b", "a", "b"]:
        s.add(n)
    print(list(s), len(s.names), s.last)
    try:
        nothing({1: None}, 2)
    except KeyError as e:
        print("KeyError", e)
    d: dict[str, dict[int, None]] = {"x": {1: None}}
    d["x"][2] = None
    print(len(d["x"]), [k for k in d["x"]], sum(k for k in d["x"]))
    f = lambda: {3: None}
    print(len(f()), f()[3])
    for k, v in d["x"].items():
        print(k, v)
    c = {(1, "a"): None, (2, "b"): None}
    print((1, "a") in c, len(c), list(c)[0])


main()
