"""Fixed-width integers wrap: an i8 ... u64 keeps its type through
+ - * // % & | ^, unary - + ~ and << >>, and wraps modulo its width; nothing raises
OverflowError. A u64 holds the whole range 0 to 2**64 - 1: bitboards of a chess board, with
the square h8 (bit 63) set, read, compare and print as CPython does. reflect.set() of a
fixed-width field wraps too. A tuple, an unpacking, a conditional expression and max()/min()
keep the type; a u64 above 2**63 - 1 divides, converts to float and hashes as itself; a
fixed-width int only compared or taken as an index (n in xs, xs.pop(n), d[n]) needs no int(x),
and a u64 above 2**63 - 1 compares there by its value (no int equals it). round(), bool() and
%d of one give what CPython gives: round() a plain int."""
from dataclasses import dataclass
from typing import Final

from snakehead import i8, i32, i64, reflect, u8, u16, u32, u64

FILE_A: Final = u64(0x0101010101010101)
FILE_H: Final = u64(0x8080808080808080)
RANK_8: Final = u64(0xFF00000000000000)
ALL: Final = ~u64(0)


@dataclass
class Board:
    white: u64
    black: u64

    def occupied(self) -> u64:
        return self.white | self.black


@dataclass
class Drone:
    armour: i32 = i32(5)


def north(bb: u64) -> u64:
    return bb << 8


def east(bb: u64) -> u64:
    return (bb << 1) & ~FILE_A


def west(bb: u64) -> u64:
    return (bb >> 1) & ~FILE_H


def popcount(bb: u64) -> int:
    n = 0
    while bb:
        bb &= bb - 1
        n += 1
    return n


def lsb(bb: u64) -> int:
    """The index of the lowest set bit: bb & -bb isolates it."""
    low = bb & -bb
    i = 0
    while low > 1:
        low >>= 1
        i += 1
    return i


def squares(bb: u64) -> list[int]:
    out: list[int] = []
    while bb != 0:
        out.append(lsb(bb))
        bb &= bb - 1
    return out


def king_moves(sq: int) -> u64:
    k = u64(1) << sq
    ring = east(k) | west(k)
    row = k | ring
    return ring | north(row) | (row >> 8)


def pick(c: bool) -> u8:
    return u8(250) if c else u8(1)


def kept() -> None:
    t = (u8(255), u8(1))
    p, q = u8(255), u8(1)
    a, b = t
    print(t[0] + 1, t, p + 1, q, a + 1, b)
    c = q == 1
    print((u8(250) if c else u8(1)) + 10, pick(c) + 10, max(u8(200), u8(100)) + 100, min(u8(3), u8(9), u8(1)) - 2)
    m = ~u64(0)
    k = u64(0xFFFFFFFFFFFFFFF7)
    print(m / 3, k / 7, k / m, 7 / m, -7 / k, m / -3, float(m), m * 1.5, hash(m), hash(k), max(m, k), min(k, u64(0)))
    xs = [1, 2, 3]
    d = {1: 2}
    n = u8(1)
    xs.insert(n, 9)
    print(xs.pop(n), n in xs, xs.index(n), xs.count(n), d.get(n, 0), d[n], n in d, "ab".zfill(n + 2))
    s = {1, 5}
    s.discard(m)
    print(m in xs, m not in d, m in s, d.get(m, -1), d.pop(m, -2), xs.count(m), len(s), bool(m), bool(u64(0)))
    dd = {1: 2, 3: 4}
    k3 = u64(3)
    dd[k3] += 1
    dd[k3] *= 2
    print(dd, dd[k3])
    del dd[k3]
    print(dd)
    r = round(u8(250))
    print(r + 10, round(m >> 2) + 1, "%d %x %d" % (u8(250), u8(3), i64(-5)), "%*d|" % (u8(4), u8(7)))


def main() -> None:
    print(FILE_A, FILE_H, RANK_8, ALL)
    print(ALL == u64(18446744073709551615), ALL > 0, RANK_8 > FILE_A, ALL == u64(-1))
    h8 = u64(1) << 63
    print(h8, h8 << 1, north(RANK_8), west(h8), east(h8))
    b = Board(u64(0xFFFF), RANK_8 | u64(0x00FF000000000000))
    occ = b.occupied()
    print(b, popcount(occ), popcount(~occ), lsb(b.black), squares(RANK_8)[-1])
    print(squares(king_moves(0)), squares(king_moves(63)), popcount(king_moves(27)))
    x = u64(5)
    x -= 7
    x *= 3
    print(x, x // 2, x % 1000, x ^ ALL, -x, +x)
    y = u8(250)
    y += 10
    print(y, u8(200) * 2, u8(3) - 5, ~u8(0), u8(255) << 4, u8(255) >> 4)
    z = i8(127)
    z += 1
    print(z, -i8(-128), i8(-7) // 2, i8(-7) % 2, i8(-128) // -1, i8(-1) >> 10)
    print(i32(2147483647) + 1, i64(-9223372036854775807) - 2, u32(0) - 1, u16(65535) + 1)
    print(1 + u8(255), 3 - u16(5), 1 << u8(10), u32(7) / 2, u8(3) ** 2)
    print(int(h8 >> 1) + 1, int(u8(255)) * 2, f"{h8:x} {ALL}", str(RANK_8), repr(u64(9)))
    counts: list[u8] = [u8(254), u8(1)]
    counts[0] += 3
    print(counts, sorted([h8, u64(1), ALL]))
    d = Drone()
    reflect.set(d, "armour", (1 << 40) + 7)   # kept modulo 2**32, as i32(x) is
    print(d.armour, d)
    kept()


if __name__ == "__main__":
    main()
