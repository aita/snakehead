# expect: ValueError: comparing tuples with a nan
import math


def main() -> None:
    x = math.sqrt(2.0) * 1e308 * 10.0
    ps = [(1.0, 2), (x - x, 1), (0.5, 3)]
    ps.sort(key=lambda p: (p[0], p[1]))
    print(ps)


if __name__ == "__main__":
    main()
