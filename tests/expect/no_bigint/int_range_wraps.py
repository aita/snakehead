# expect: wrapped: -9223372036854775808 -9223372036854775808 0 -9223372036854775808 0 0 5
"""What wraps under a comparison, a min() or a max() that would bound it, were it not to wrap (SPEC.md
3.3, 8.1 item 20): the compiler takes no range from it (docs/design/integers.md 2.3). The line is printed on stderr
and the program stops with exit status 1 (the expect form)."""
import sys


def one_bound(x: int) -> int:
    if x < 0:
        return 0
    z = min(x + 1, 2)
    return z


def least(x: int) -> int:
    return min(abs(x), 2)


def quotient(x: int) -> int:
    if x < 0:
        return max(x // -1, 0)
    return 1


def product(x: int) -> int:
    if 0 <= x <= 2**40:
        y = x * x
        return min(y, 5)
    return 1


def counted(n: int) -> int:
    total = 0
    for i in range(4):
        total += 2**62 * n
    return total


def main() -> None:
    one = len(sys.argv)
    top = (1 << 62) * one - 1 + (1 << 62) * one
    low = -top - one
    values = [one_bound(top), least(low), quotient(low), min(top + one, one), product((1 << 32) * one), counted(one), product(3 * one)]
    sys.exit("wrapped: " + " ".join([str(v) for v in values]))


if __name__ == "__main__":
    main()
