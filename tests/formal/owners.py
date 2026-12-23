# Integers given back early (theories/Owner.v): the locals whose old value the compiler frees when
# they are assigned, checked: nothing else may hold the integer.
from collections.abc import Callable


def fib(n: int) -> int:
    a = 0
    b = 1
    for _ in range(n):
        a, b = b, a + b
    return a


# c's integer goes to a and b, so none of the three is its only owner
def twice(n: int) -> int:
    a = 3**200 + n
    b = 0
    c = 7**200 + n
    for _ in range(4):
        a, b, c = c, c, a + 1
        a = a + 1
    return a - b + c


# kept in a list: not followed
def listed(n: int) -> list[int]:
    out: list[int] = []
    x = n * n
    for i in range(3):
        x = x * x
        out.append(x)
    return out


# shared with a closure
def shared(n: int) -> int:
    a, b = 3**200 + n, 5**200 + n
    get: Callable[[], int] = lambda: a - b
    a, b = b * 2, a * 2
    return get()


def moved(n: int) -> int:
    x = n + 1
    y = n * 3
    while x < 10**40:
        t = x * y
        y = x
        x = t
    return x // 7


def main() -> None:
    print(fib(300), twice(1) % 1000003, listed(3), shared(1) % 1000003, moved(5))


if __name__ == "__main__":
    main()
