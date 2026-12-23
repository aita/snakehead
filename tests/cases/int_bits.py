"""int.bit_length() (small, 64-bit edges, big, negative, bool) and math.isqrt of a large int,
which uses it; a module constant named HUGE (a macro of Emscripten's <math.h>, escaped); negative
constants past 64 bits (a Constant's layout, on 32-bit targets too)."""
import math

HUGE = -(2**70)


def bits(x: int) -> int:
    return x.bit_length()


def main() -> None:
    for x in [0, 1, -1, 7, 8, -8, 255, 256, 2**62 - 1, 2**62, -(2**62), -(2**62) - 1, 2**63 - 1, -(2**63), 2**63, 2**64, -(2**64), 10**40, -(10**40)]:
        print(x, bits(x), x.bit_length())
    print(True.bit_length(), False.bit_length(), (5).bit_length())
    big = 3**5000
    print(big.bit_length(), math.isqrt(big) % 1000003, math.isqrt(big * big) == big, math.isqrt(2**64 - 1))
    print(HUGE, HUGE // 7, HUGE % 7, -HUGE, HUGE.bit_length(), -(2**100) + 1, [-(2**65), -(10**30)])


main()
