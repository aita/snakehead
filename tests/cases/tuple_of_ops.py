"""A tuple[int, ...] with +, *, ==, != and < against another one or a fixed tuple of another
length, as CPython computes them and mypy types them (a tuple[int, ...])."""


def collect(*args: int) -> tuple[int, ...]:
    return args


def main() -> None:
    t: tuple[int, ...] = (1, 2)
    u = (1, 2, 3)
    print(t + u, u + t, t * 2, 2 * t, t * 0, t < u, t == u, u == t, u < t, t != u)
    v = collect(1, 2)
    w = v
    v += (3,)
    print(v, w, collect(1, 2), v == collect(1, 2, 3), v != (1, 2, 3), collect() < (1,), (5,) > collect(4, 9))
    print(sorted([collect(2), collect(1, 5), collect(1)]), max(collect(1), collect(0, 9)), min([collect(3), collect(2, 1)]))
    print(collect(1) + collect(2, 3) == (1, 2, 3), t <= (1, 2), t >= (1, 2, 0))
    r = collect(7)
    r2 = r
    r *= 3
    print(r, r2)


main()
