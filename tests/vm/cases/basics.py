# SPDX-License-Identifier: MIT
def fib(n: int) -> int:
    return n if n < 2 else fib(n - 1) + fib(n - 2)


def main() -> None:
    xs: list[str] = []
    for i in range(20):
        xs.append(str(i) * 2)
    total = 0.5
    k = 0
    while k < 10:
        total = total * 1.5
        k += 1
    print(fib(20), len(xs), xs[3], total, f"{3.14159:.2f}", 7 // 2, 7 / 2, -7 % 3)


main()
