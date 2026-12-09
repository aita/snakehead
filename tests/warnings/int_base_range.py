"""Constant operations that always fail raise when they run, as CPython's, and are warned of
when compiling (always-raises): a bad int() base, a zero divisor, a negative
shift count."""


def main(n: int, x: float) -> None:
    print(int("10", 1))
    print(int("10", base=37))
    print(n // 0, n % 0, n / 0)
    print(x / 0.0, x // 0, x % 0.0)
    print(n << -1, n >> -2)
    print(n // 1, n << 1, int("10", 0), int("z", 36))


if __name__ == "__main__":
    main(1, 1.0)
