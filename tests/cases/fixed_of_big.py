"""A fixed-width value made from, or combined with, an int past 64 bits: wrapped to the width, and a
shift by such a count shifts everything out."""
from snakehead.types import i8, i32, i64, u8, u32, u64


def big(n: int) -> int:
    return 2**70 + n


def low(n: int) -> int:
    return -(2**70) - n


print(i64(big(5)), u64(big(5)), i32(big(5)), u8(big(5)), i8(low(5)), i64(low(5)), u64(low(5)), u32(low(5)))
print(i64(5) * big(5), i64(5) + big(5), u64(5) - big(5), i32(5) ^ big(1), i64(big(5)) ^ i64(200))
print(i64(5) == big(5), i64(5) < big(5), u64(2**64 - 1) == 2**64 - 1, str(u64(2**64 - 1)))
print(i32(5) >> big(0), i32(-5) >> big(0), i32(5) << big(0), i64(5) // big(5), big(5) % i64(3))
z = i64(5)
z *= big(5)
xs = [i32(5), i32(6)]
xs[0] <<= big(0)
xs[1] += big(1)
y = u8(5)
y >>= big(0)
print(z, xs, y)
try:
    print(i32(5) << low(0))
except ValueError as e:
    print(e)
