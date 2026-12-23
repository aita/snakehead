"""Integers given back early (big ones), where a second reference to one is easy to miss: a tuple
assignment that gives one object to two targets, and one whose targets a closure shares."""
from collections.abc import Callable


def twice(n: int) -> None:
    a = 3**200 + n
    b = 5**200 + n
    c = 7**200 + n
    for _ in range(4):
        a, b, c = c, c, a + 1
        a = a + 1
        d = a * 3 + 11**180
        print(b % 1000003, a % 1000003, c % 1000003, d % 1000003)


def shared(n: int) -> Callable[[], int]:
    a, b = 3**200 + n, 5**200 + n
    get: Callable[[], int] = lambda: a + b
    for i in range(6):
        a, b = a * 3 + i, b * 5 + a
        print(get() % 1000003)
    keep = [a, b]
    a, b = 7**200 + n, 11**200 + n
    x = 13**190 + n
    y = 17**190 + n
    print(keep[0] % 1000003, keep[1] % 1000003, x % 1000003, y % 1000003)
    return get


def rotated(n: int) -> None:
    a = 3**99 + n
    b = 5**99 + n
    c = 7**99 + n
    for i in range(5):
        a, b, c = b, c, a
        if i == 2:
            continue
        a = a + b
        t = c
        c = t * 2
    print(a, b, c)


def main() -> None:
    twice(1)
    print(shared(1)() % 1000003)
    rotated(1)


if __name__ == "__main__":
    main()
