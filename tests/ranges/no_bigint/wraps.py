# An operation that may leave 64 bits wraps: its result has no range, nor one bound of one (docs/design/integers.md 2.3).

from snakehead.types import u64


def one_bound(x: int) -> int:
    if x < 0:
        return 0
    z = min(x + 1, 2)      # x + 1 of 2**63 - 1 is -2**63: at most 2, not [1, 2]
    return z


def of_the_least(x: int) -> int:
    if x < 0:
        return min(abs(x), 2) + max(-x, 0) + max(x // -1, 0)     # each of -2**63 is itself
    return 0


def products(x: int) -> int:
    if 0 <= x <= 2**40:
        y = x * x          # past 64 bits
        z = x * 2**20      # inside them
        return min(y, 5) + min(z, 5) + (x << 30) + (x << 20) + x**2
    return 0


def counted() -> int:
    a = 0
    b = 0
    for i in range(4):
        a += 2**62         # 2**64 after four
        b += 2**60
    return a + b


def kept(x: int) -> int:
    a = 2**63 - 1          # folded, wrapping on the way
    b = -(2**63)
    return a % 10 + (x & 0xFF) * 3 + (x % 7) + (x >> 3) + b % 10


def unsigned(n: u64) -> int:
    return abs(n)          # one past 2**63 - 1 raises: no int is that large


def main() -> None:
    print(one_bound(2**63 - 1), of_the_least(-5), products(3), counted(), kept(9), unsigned(u64(7)))


if __name__ == "__main__":
    main()
