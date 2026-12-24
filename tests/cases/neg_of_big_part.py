# Minus an expression with a constant part past 64 bits, which is no constant itself.
def two(n: int) -> int:
    return n


def main() -> None:
    n = two(2)
    print(-(10**19 - n), -(10**19 - two(2)), -(n + 2**63), -(2**64 * n - 1), -(-(2**63) - n))
    print(-(n - 10**19) // 3, -(10**19) + n, -(2**63 - 1 + n), [-(10**19 - two(3)), n])


main()
