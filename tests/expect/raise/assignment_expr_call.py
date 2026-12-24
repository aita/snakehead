# expect: ValueError: zero
# expect-line: 6
# expect-cpython: ValueError
def f(k: int) -> int:
    if k == 0:
        raise ValueError("zero")
    return 10 // (k - 1)


def g(xs: list[int]) -> int:
    if (a := f(2)) > 5 and (b := f(xs[0])) > 3:
        return a + b
    return 0


def h(xs: list[int]) -> int:
    return 1 + (y := xs[5]) + y


for arg in ([0], [1]):
    try:
        g(arg)
    except (ValueError, ZeroDivisionError) as e:
        print(type(e).__name__, e)
g([0] if h([1, 2, 3, 4, 5, 6]) else [1])
