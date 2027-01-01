"""int() and abs() of fixed-width integers at the extremes, as compiled code has them:
a u64 above 2**63 - 1 is the int, and a signed minimum's abs is its magnitude (with big
integers off, int = "native", the first is an OverflowError and the second wraps)."""

from snakehead.types import i8, i32, i64, u8, u64

print(abs(i8(-128)), abs(i32(-2147483647 - 1)), abs(u8(200)))
print(abs(i64(-9223372036854775807 - 1)))
big = u64(0) - u64(1)
try:
    print(int(big))
except OverflowError as e:
    print("int", str(e))
try:
    print(abs(big))
except OverflowError as e:
    print("abs", str(e))
