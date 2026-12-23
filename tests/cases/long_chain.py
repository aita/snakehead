"""Chains of 400 operators: in C++ parts of them are held in temporaries, as compilers limit how
deep an expression nests."""


def ints(n: int, m: int) -> int:
    return (
        n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
        + n
        + m
    )


def mixed(n: int) -> int:
    return (
        n * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
        + 1
        - n * 2 * 3
        - n
    )


def floats(x: float) -> float:
    return (
        x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
        + x
    )


def strs(s: str) -> str:
    return (
        s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
        + s
    )


def main() -> None:
    print(ints(1, 2), ints(2**62, -(2**70)), mixed(7), mixed(2**64))
    print(floats(0.5), len(strs("ab")))
    big = 2**63
    total = 0
    for i in range(3):
        total += ints(big + i, i)
    print(total)


if __name__ == "__main__":
    main()
