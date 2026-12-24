"""Int expressions whose low bits alone are read (docs/design/integers.md section 9): under a
constant mask, a remainder by a power of two or a conversion to a fixed width, computed in 64 bits
that wrap whatever the size of what they are made of; and the operations beside them that need the
whole value. tests/int_fuzz_test.py tries random ones."""
from snakehead.types import i32, u8, u32, u64

VALUES = [0, 1, -1, 7, -8, 2**31 - 1, 2**31, -(2**31), 2**32 + 1, 2**61, 2**62 - 1, 2**62, -(2**62), -(2**62) - 1,
          2**63 - 1, 2**63, -(2**63), -(2**63) - 1, 2**64 - 1, 2**64, -(2**64), 2**90 + 12345, -(2**90) - 1]


class Rng:
    def __init__(self, seed: int) -> None:
        self.state = seed & 0x7FFFFFFF

    def below(self, n: int) -> int:
        self.state = (self.state * 1103515245 + 12345) & 0x7FFFFFFF
        return self.state % n


def masked(a: int, b: int) -> list[int]:
    return [
        (a * b + 12345) & 0x7FFFFFFF,
        0xFFFF & (a - b),
        (a * a * b) & 0xFFFFFFFFFFFFFFFF,        # 64 bits: past a machine integer that is signed
        (a * b) & 0x7FFFFFFFFFFFFFFF,
        (a * b) & 0x1FFFFFFFFFFFFFFFF,           # 65 bits: the whole value
        (a * b) & -256,                          # a negative mask keeps every high bit
        (~a ^ b) & 0xFF,
        (-a + (b << 13)) & 0xFFFFFFFF,
        ((a << 64) + b) & 0xFFFF,                # nothing of a is left
        ((a | b) - (a & b)) & 0x3FFFFFFFFFFFFFFF,
        (a >> 3) & 0xFFFF,                       # a shift right needs the bits above
        (a // 7 + b) & 0xFFFF,
        a & 0,
    ]


def remainders(a: int, b: int) -> list[int]:
    return [(a + b) % 2, (a * b) % 256, (a - b) % 2**32, (a * 3) % 2**63, (a * b) % 2**64, (a * b) % 2**70,
            (a + b) % 1, (a + b) % -8, (a + b) % 10, (a * b) // 2**32]


def widths(a: int, b: int) -> tuple[u8, i32, u32, u64]:
    return (u8(a + b), i32(a * b), u32(a * b + 1), u64(a * b - 1))


def shifted(a: int, n: int) -> int:
    return (a << n) & 0xFFFFFFFF


def one_value(a: int) -> int:
    """The mask of a value on its own, held as a machine integer after it."""
    low = a & 0xFF
    high = (a >> 8) & 0xFF
    return low * 256 + high - (low if low > high else 0)


def main() -> None:
    for a in VALUES:
        for b in (3, -5, 2**62 - 1, -(2**63), 2**70 + 1):
            print(a, b, masked(a, b), remainders(a, b))
            print(widths(a, b), one_value(a))
    print([shifted(5, n) for n in (0, 1, 31, 32, 63, 64, 200)], shifted(-(2**70) - 1, 3))
    try:
        print(shifted(1, -1))
    except ValueError as e:
        print("ValueError:", e)
    rng = Rng(2**80 + 99)
    xs = [3, 1, 4, 1, 5]
    print(sum(xs[rng.below(len(xs))] for _ in range(1000)), rng.state)
    print([rng.below(n) for n in (1, -7, 2**40, 2**65, -(2**65))])
    try:
        rng.below(0)
    except ZeroDivisionError as e:
        print("ZeroDivisionError:", rng.state)
    print((2**100 + 7) & 0xFF, -1 % 2**64, 10**30 % 2**64)


if __name__ == "__main__":
    main()
