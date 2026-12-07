"""(x << n) & mask with a constant mask that is not negative is one operation: the mask's bits
are below whatever x << n loses (it wraps past 64 bits), so it is CPython's value for every x.
A mask that is negative, or not a constant, leaves the shift as it is (it fits here). Int's %
over every combination of signs (the unsigned remainder where neither operand is negative)."""
from typing import Final

M32: Final = 0xFFFFFFFF
M63: Final = 0x7FFFFFFFFFFFFFFF
BIG: Final = 0x7FFF_FFFF_FFFF_FFFF
LOW: Final = -0x7FFF_FFFF_FFFF_FFFF - 1


class Rng:
    """A 32-bit xorshift: the idiom the masked shift is for."""

    def __init__(self, seed: int) -> None:
        self.state = seed

    def next(self) -> int:
        x = self.state
        x ^= (x << 13) & M32
        x ^= x >> 17
        x ^= (x << 5) & M32
        self.state = x
        return x


def masked(x: int, n: int) -> list[int]:
    return [(x << n) & M32, M32 & (x << n), (x << n) & 0xFF, (x << n) & M63, (x << n) & 0, (x << 1) & 1]


def calls(log: list[int], v: int) -> int:
    log.append(v)
    return v


def mods(a: int, b: int) -> list[int]:
    return [a % b, -a % b, a % -b, -a % -b]


def lowest(a: int, b: int) -> list[int]:
    """With the lowest int, which has no negation."""
    return [a % b, 0 % b, 5 % b, -5 % b]


def main() -> None:
    for x in [0, 1, -1, 12345, -12345, 1 << 40, -(1 << 40), BIG, LOW, BIG - 1, LOW + 1]:
        for n in [0, 1, 5, 13, 31, 32, 33, 62, 63, 64, 70, 200]:
            print(x, n, masked(x, n))
    # past 64 bits: CPython's value, where x << n alone would wrap
    print((BIG << 13) & M32, (LOW << 5) & M32, M32 & (BIG << 62), (BIG << 63) & M63, (-1 << 64) & M63)
    # the operands keep their order, and the mask has none
    log: list[int] = []
    print((calls(log, 3) << calls(log, 4)) & M32, M32 & (calls(log, 5) << calls(log, 6)), log)
    # a negative mask keeps the high bits: the shift is not fused, and fits here
    print((12345 << 13) & -256, -256 & (-12345 << 13), (1 << 62) & LOW)
    # a mask that is not a constant: checked too
    mask = M32
    print((12345 << 13) & mask)
    rng = Rng(2463534242)
    print([rng.next() for _ in range(8)], rng.state)
    rng = Rng(BIG)   # a state past 32 bits: its high bits stay, the shifts' do not
    print([rng.next() for _ in range(4)])
    for a in [0, 1, 7, 8, 12345, BIG, BIG - 1]:
        for b in [1, 2, 7, 8, 12345, BIG]:
            print(a, b, mods(a, b))
    for b in [7, -7, BIG, -1, LOW]:
        print(b, lowest(LOW, b), lowest(b, LOW))


if __name__ == "__main__":
    main()
