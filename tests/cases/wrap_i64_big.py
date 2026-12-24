"""i64 and wrap_i64 of ints past 64 bits wrap, as the narrower types do."""

from snakehead import i64, u64, i32, wrap_i64


def f(n: int) -> None:
    print(i64(n), wrap_i64(n), u64(n), wrap_i64(n * n), wrap_i64(-n))


for k in [0, 5, 2**63 - 1]:
    f(k)


def g(n: int) -> None:
    a = wrap_i64(n)
    b = a + i64(1)
    print(a, b, a * a, int(a) + 1)


g(2**64 + 7)
g(2**63)
g(-(2**63) - 1)
