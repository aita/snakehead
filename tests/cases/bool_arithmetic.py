"""A bool where CPython takes its int (bool derives from int): arithmetic, unary operators,
int(), float(), abs() and comparisons with ints, all giving ints (floats), as in CPython."""


def main() -> None:
    three: int = 3
    one: int = 1
    print(True + True, -True, abs(True), int(True), 5 > three == True, 5 > one == True)
    t = True
    f = False
    print(t + 1, t * 2.5, t - f, t / 2, t // 1, t % 2, t ** 3, t << 3, t & 3, t | f, t ^ t, 7 - t)
    print(float(t), int(f), abs(f), -f, +t, t < 2, f < t, t == 1, 1 == t, t >= f, 1 < t + t <= 2)
    n = 3
    n += t
    n -= f
    print(n, sum([int(t), int(f), int(t)]), 2.0 == t + t)
    flags = [True, False, True]
    print(sum(int(x) for x in flags), [x * 10 for x in flags])


main()
