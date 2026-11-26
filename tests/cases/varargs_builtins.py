"""*args (a tuple[T, ...]) through the builtins that take a sequence (specification 3.4): len,
sorted, reversed, iter, map, filter, frozenset, as CPython gives them."""


def describe(*xs: int) -> None:
    print(len(xs), sorted(xs), list(reversed(xs)))
    it = iter(xs)
    print(next(it), next(it))
    print(sum(map(abs, xs)), list(filter(lambda v: v > 0, xs)))
    print(frozenset(xs) == frozenset(sorted(xs)), sorted(frozenset(xs)))


def main() -> None:
    describe(3, -1, 2, 3)
    describe(5, 4)


if __name__ == "__main__":
    main()
