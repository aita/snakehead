"""enumerate() with a start past 64 bits, as a value stepped while the program allocates: the count is
an object of the iterator's."""


def churn(n: int) -> int:
    total = 0
    for i in range(n):
        total += len([str(i), str(i + 1)])
        total += ((1 << 90) + i) % 7
    return total


def main() -> None:
    it = enumerate(["a", "b", "c", "d"], (1 << 80) + 5)
    total = 0
    for _ in range(4):
        n, x = next(it)
        total += churn(30)
        print(n, x)
    print(total > 0)


main()
