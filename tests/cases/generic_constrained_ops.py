"""Operators on a type parameter constrained to int and float: / gives a float, // and % keep
the type (CPython's floor semantics for each), and unary minus."""


def ratio[N: (int, float)](a: N, b: N) -> float:
    return a / b


def split[N: (int, float)](a: N, b: N) -> tuple[N, N]:
    return (a // b, a % b)


def negated[N: (int, float)](a: N) -> N:
    return -a


def mean[N: (int, float)](xs: list[N]) -> float:
    total = xs[0] - xs[0]
    for x in xs:
        total = total + x
    return sum_ratio(total, xs)


def sum_ratio[N: (int, float)](total: N, xs: list[N]) -> float:
    count = xs[0] // xs[0]
    for _ in xs[1:]:
        count = count + xs[0] // xs[0]
    return total / count


def main() -> None:
    print(ratio(7, 2), ratio(7.5, 2.5), ratio(-7, 2))
    print(split(7, 2), split(-7, 2), split(7.5, 2.0), split(-7.5, 2.0))
    print(negated(3), negated(-2.5))
    print(mean([1, 2, 4]), mean([0.5, 1.5]))


if __name__ == "__main__":
    main()
