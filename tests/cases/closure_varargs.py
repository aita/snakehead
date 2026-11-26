"""A nested function with a positional-only parameter, *args, keyword-only parameters and a
default computed when the def runs (specification 6), called as CPython calls it."""


def outer(base: int) -> None:
    scale = base * 2

    def f(a: int, /, *rest: int, k: int = scale, m: str = "x") -> str:
        return f"{a} {sum(rest)} {k} {m}"

    print(f(1))
    print(f(1, 2, 3, k=5))
    print(f(1, m="y"))
    xs = [4, 5]
    print(f(0, *xs))


def main() -> None:
    outer(10)


if __name__ == "__main__":
    main()
