# expect: ValueError: cannot use a nan as a dict key or a set element
import math


def main() -> None:
    s = {(1.0, 3)}
    x = math.sqrt(2.0) * 1e308 * 10.0
    print((x - x, 3) in s)


if __name__ == "__main__":
    main()
