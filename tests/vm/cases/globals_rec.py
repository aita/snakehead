# SPDX-License-Identifier: MIT
counter = 0
names: list[str] = []


def bump(name: str) -> int:
    global counter
    counter += 1
    names.append(name)
    return counter


def hanoi(n: int, a: str, b: str, c: str, moves: list[str]) -> None:
    if n == 0:
        return
    hanoi(n - 1, a, c, b, moves)
    moves.append(a + c)
    hanoi(n - 1, b, a, c, moves)


def collatz(n: int) -> int:
    steps = 0
    while n != 1:
        n = n // 2 if n % 2 == 0 else 3 * n + 1
        steps += 1
    return steps


def main() -> None:
    bump("a")
    bump("b")
    print(counter, names)
    moves: list[str] = []
    hanoi(10, "A", "B", "C", moves)
    print(len(moves), moves[:3])
    best = 0
    arg = 0
    for i in range(1, 3000):
        s = collatz(i)
        if s > best:
            best = s
            arg = i
    print(arg, best)
    big = 1
    for _ in range(70):
        big = big * 3 % 1000000007
    print(big, 2**62, -(2**62) // -1, 10**18 + 10**18)
    print(1.0 / 3, 2.5e-7, 1e22, float("inf"), round(2.5), round(3.5), abs(-4), abs(-2.5))
    print(True and False, True or False, not True, 3 if 1 < 2 < 3 else 4)


main()
