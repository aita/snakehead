# x[i] op= v reads x[i] before it evaluates v: where both raise, x[i]'s error is the one raised.
def none(xs: list[int]) -> int:
    return xs.index(99)


def main() -> None:
    xs = [1, 2]
    ds = {"a": 1.5}
    ys = [[1], [2]]
    for n in range(12):
        i = 5 if n % 2 == 0 else 1
        k = "zz" if n % 2 == 0 else "a"
        try:
            if n < 2:
                xs[i] *= xs.index(99)
            elif n < 4:
                xs[i] += none(xs)
            elif n < 6:
                ds[k] += float("no")
            elif n < 8:
                ys[i] += ys[7]
            elif n < 10:
                xs[i] //= int("x") % 7
            else:
                xs[i] -= {1: 2}[i + 10]
        except (IndexError, KeyError, ValueError) as e:
            print(n, type(e).__name__, e)
    print(xs, ds, ys)


main()
