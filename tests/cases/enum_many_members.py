"""An Enum of many members, looped over by a statement, a comprehension, a generator and any();
tuples of many items beside it. (The members are an array of numbers: no root for the collector.)"""
from enum import Enum, IntEnum
from typing import Iterator


class E(IntEnum):
    A1 = 1
    A2 = 2
    A3 = 3
    A4 = 4
    A5 = 5
    A6 = 6
    A7 = 7
    A8 = 8
    A9 = 9
    A10 = 10
    A11 = 11
    A12 = 12
    A13 = 13
    A14 = 14
    A15 = 15
    A16 = 16
    A17 = 17
    A18 = 18
    A19 = 19
    A20 = 20
    A21 = 21
    A22 = 22
    A23 = 23
    A24 = 24
    A25 = 25
    A26 = 26
    A27 = 27
    A28 = 28
    A29 = 29
    A30 = 30
    A31 = 31
    A32 = 32
    A33 = 33
    A34 = 34
    A35 = 35
    A36 = 36
    A37 = 37
    A38 = 38
    A39 = 39
    A40 = 40


class S(Enum):
    B1 = "s1"
    B2 = "s2"
    B3 = "s3"
    B4 = "s4"
    B5 = "s5"
    B6 = "s6"
    B7 = "s7"
    B8 = "s8"
    B9 = "s9"
    B10 = "s10"
    B11 = "s11"
    B12 = "s12"
    B13 = "s13"
    B14 = "s14"
    B15 = "s15"
    B16 = "s16"
    B17 = "s17"
    B18 = "s18"
    B19 = "s19"
    B20 = "s20"
    B21 = "s21"
    B22 = "s22"
    B23 = "s23"
    B24 = "s24"
    B25 = "s25"
    B26 = "s26"
    B27 = "s27"
    B28 = "s28"
    B29 = "s29"
    B30 = "s30"
    B31 = "s31"
    B32 = "s32"
    B33 = "s33"
    B34 = "s34"
    B35 = "s35"
    B36 = "s36"
    B37 = "s37"
    B38 = "s38"
    B39 = "s39"
    B40 = "s40"


class P:
    def __init__(self, n: int) -> None:
        self.n = n


def walk() -> Iterator[E]:
    for e in E:
        yield e


def texts() -> Iterator[str]:
    for s in S:
        yield s.value
    for t in ("t0", "t1", "t2", "t3", "t4", "t5", "t6", "t7", "t8", "t9", "t10", "t11", "t12", "t13", "t14", "t15", "t16", "t17", "t18", "t19", "t20", "t21", "t22", "t23", "t24", "t25", "t26", "t27", "t28", "t29", "t30", "t31", "t32", "t33", "t34", "t35", "t36", "t37", "t38", "t39"):
        yield t


def objs() -> int:
    k = 0
    for p in (P(0), P(1), P(2), P(3), P(4), P(5), P(6), P(7), P(8), P(9), P(10), P(11), P(12), P(13), P(14), P(15), P(16), P(17), P(18), P(19), P(20), P(21), P(22), P(23), P(24), P(25), P(26), P(27), P(28), P(29), P(30), P(31), P(32), P(33), P(34), P(35), P(36), P(37), P(38), P(39)):
        k += p.n
    return k


def wide() -> Iterator[int]:
    ps = (P(0), P(1), P(2), P(3), P(4), P(5), P(6), P(7), P(8), P(9), P(10), P(11), P(12), P(13), P(14), P(15), P(16), P(17), P(18), P(19), P(20), P(21), P(22), P(23), P(24), P(25), P(26), P(27), P(28), P(29), P(30), P(31), P(32), P(33), P(34), P(35), P(36), P(37), P(38), P(39))
    yield ps[0].n
    a = ps
    yield a[39].n
    print(len(ps), ps[3].n)


def many() -> tuple[str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str, str]:
    q = (str("t0"), str("t1"), str("t2"), str("t3"), str("t4"), str("t5"), str("t6"), str("t7"), str("t8"), str("t9"), str("t10"), str("t11"), str("t12"), str("t13"), str("t14"), str("t15"), str("t16"), str("t17"), str("t18"), str("t19"), str("t20"), str("t21"), str("t22"), str("t23"), str("t24"), str("t25"), str("t26"), str("t27"), str("t28"), str("t29"), str("t30"), str("t31"), str("t32"), str("t33"), str("t34"), str("t35"), str("t36"), str("t37"), str("t38"), str("t39"))
    return q


for e in E:
    print(e.value, end=" ")
print()
for i, s in enumerate(S):
    print(i, s.name, s, end=" ")
print([e for e in E if e % 7 == 0], [s.value for s in S][:3], {s: s.value for s in S}[S.B4])
print(len(E), len(S))
print(sum(int(e) for e in walk()), "".join(texts()), objs(), sum(wide()))
m = many()
print(m[0], m[-1], len(m), "t3" in m)
for x in reversed([e for e in E]):
    print(int(x), end=",")
print(any(e > 39 for e in E), [a.name + b.name for a, b in zip([e for e in E], [s for s in S])][:2])
