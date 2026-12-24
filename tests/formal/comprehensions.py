# Comprehensions: the statements that build the list run before the statement, where nothing it
# evaluates before the comprehension can tell (literals and locals only). After a call, a
# comprehension stays outside the slice (`late`: the call's effects come first in CPython).
def squares(n: int) -> list[int]:
    return [i * i for i in range(n)]


def evens(xs: list[int]) -> list[int]:
    ys = [x for x in xs if x % 2 == 0]
    return ys


def total(xs: list[int]) -> int:
    s = 0
    for v in [x + 1 for x in xs]:
        s += v
    return s


def noisy() -> int:
    print("noisy")
    return 2


def late(xs: list[int]) -> int:
    return noisy() + len([x for x in xs if x > 1])


def after_tests(xs: list[int], w: int) -> int:  # the ranges of w and n inside the comprehensions
    n = w - 3
    if w < 1 or n > 9 or any([x + (w + 1) > 30 for x in xs]):
        return 0
    if n > 0 and all([x != n + 1 for x in xs]):
        return len([w + n for _ in xs] if w > 5 else [n - 1 for _ in xs])
    return w


def main() -> None:
    xs = squares(5)
    print(len(xs), len(evens(xs)), total(xs), late(xs))
    print(after_tests(xs, 3), after_tests(xs, 7), after_tests([1], 9), after_tests([], 0))
    print(len([w for w in ["a", "bb"] if len(w) > 1]))


main()
