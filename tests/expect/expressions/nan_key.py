# expect: ValueError: cannot use a nan as a dict key or a set element
import math


def main() -> None:
    d: dict[float, int] = {1.0: 1}
    x = math.sqrt(2.0) * 1e308 * 10.0
    d[x - x] = 2
    print(d)


if __name__ == "__main__":
    main()
