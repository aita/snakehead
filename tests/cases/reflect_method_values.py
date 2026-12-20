from snakehead import reflect


class Counter:
    def __init__(self) -> None:
        self.n = 0

    def bump(self, k: int) -> int:
        self.n += k
        return self.n

    def name(self) -> str:
        return "counter"


def run(c: Counter, ops: list[str]) -> None:
    for op in ops:
        f = reflect.method(c, op, int, int)
        print(op, f(2))


def main() -> None:
    c = Counter()
    run(c, ["bump", "bump"])
    try:
        run(c, ["name"])
    except TypeError as e:
        print(e)
    handlers: dict[str, reflect.Method0[str]] = {"n": reflect.method(c, "name", str)}
    print(handlers["n"]())


if __name__ == "__main__":
    main()
