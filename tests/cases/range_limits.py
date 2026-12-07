"""range() loops at either end of the 64-bit span and with steps near 2**63 (the values stay
in 64 bits, so CPython prints the same): a forward loop whose step would carry its counter past
the limit ends where CPython's does (snakehead::range_step, or `i += step` only where that
cannot wrap), and reversed(range(...)) counts down by the number of values, so its bound
`start - step` never wraps (SPEC.md 3.3: int arithmetic wraps)."""
import sys
from typing import Final

LO: Final = -(2**63)
HI: Final = 2**63 - 1


def forward(start: int, stop: int, step: int) -> list[int]:
    out: list[int] = []
    if step == 3:
        for i in range(start, stop, 3):
            out.append(i)
    elif step == -3:
        for i in range(start, stop, -3):
            out.append(i)
    elif step > 0:
        for i in range(start, stop, HI):
            out.append(i)
    else:
        for i in range(start, stop, LO):
            out.append(i)
    return out


def backward(start: int, stop: int) -> list[int]:
    return [i for i in reversed(range(start, stop))]


def backward_by(start: int, stop: int, step: int) -> list[int]:
    out: list[int] = []
    if step == 2:
        for i in reversed(range(start, stop, 2)):
            out.append(i)
    elif step == -1:
        for i in reversed(range(start, stop, -1)):
            out.append(i)
    elif step > 0:
        for i in reversed(range(start, stop, HI)):
            out.append(i)
    else:
        for i in reversed(range(start, stop, LO)):
            out.append(i)
    return out


def main() -> None:
    xs = [0] * (2 + len(sys.argv))
    # a length stop and a huge step: one value
    big: list[int] = []
    for i in range(1, len(xs), HI):
        big.append(i)
    print(big)
    print(forward(HI - 7, HI, 3), forward(LO + 7, LO, -3))
    print(forward(0, HI, 1), forward(-5, HI, 1), forward(5, LO, -1), forward(0, LO, -1))
    print(backward(LO, LO + 5), backward(HI - 5, HI), backward(LO, LO + 1), backward(HI - 1, HI))
    print(backward_by(HI, HI - 10, -1), backward_by(LO + 10, LO, -1))
    print(backward_by(LO, LO + 9, 2), backward_by(HI - 9, HI, 2))
    print(backward_by(LO + 5, HI, 9), backward_by(HI, LO, -9), backward_by(LO, HI, 9))
    print(backward(3, 3), backward_by(LO, LO, 2), backward_by(HI, HI, -1))
    total = 0
    for i in reversed(range(LO, LO + 5)):
        total += 1
    for i in reversed(range(len(xs))):
        total += i
    print(total)


if __name__ == "__main__":
    main()
