# SPDX-License-Identifier: MIT
"""Fixed-width types in the VM: i8 ... u32 and i64 wrap modulo their width through
+ - * // % & | ^ << >>, unary - and ~, in fields, lists, locals and results; f32(x) rounds to
the nearest float32 (an OverflowError beyond its range, checked when the program runs), f64(x) is x."""
from dataclasses import dataclass

from snakehead import f32, f64, i8, i16, i32, i64, u8, u16, u32, wrap_i8, wrap_i32, wrap_u8, wrap_u16


@dataclass
class Pixel:
    r: u8
    g: u8
    b: u8
    alpha: f32 = f32(1.0)


class Unit:
    def __init__(self, hp: int) -> None:
        self.hp = i32(hp)
        self.speed: f32 = f32(0.1)
        self.mass = f64(2.5)

    def hit(self, damage: int) -> None:
        left = self.hp - damage
        self.hp = i32(left) if left > 0 else i32(0)


def channel(v: u8, by: int) -> u8:
    s = int(v) + by
    return u8(s if s < 255 else 255)


def total(xs: list[i32]) -> int:
    s = 0
    for x in xs:
        s += int(x)
    return s


def halve(v: u16) -> u16:
    return u16(v // 2)


def big(n: int) -> i64:
    return i64(n * 1000000)


def main() -> None:
    u = Unit(10)
    u.hit(3)
    print(u.hp, u.speed, u.mass, u.hp * 2 + 1, u.hp / 4)
    p = Pixel(u8(250), u8(10), u8(0))
    p.r = channel(p.r, 10)
    print(p, p.r + p.g, p.alpha)
    xs: list[i32] = [i32(1), i32(-2), i32(30000)]
    xs.append(i32(len(xs)))
    xs[0] = i32(xs[0] + 100)
    xs[1] += 2147483647
    print(xs, total(xs), len(xs))
    print(halve(u16(65535)), big(3), i8(-128), u32(4000000000) + 1)
    print(wrap_u8(300), wrap_i8(200), wrap_i32(2147483648), wrap_u16(-1))
    a = i8(100)
    b = u8(3)
    n = 3
    print(a + a, a * n, -i8(-128), ~a, ~b, a << 2, i8(-7) >> 1, i8(-7) // 2, i8(-7) % 2, b - 5)
    print(u32(7) // u32(2), u32(0) - 1, i16(-32768) // -1, a & 0x0F, a | 0x80, a ^ -1)
    w = i64(9223372036854775807)
    print(w + 1, w * 2, i64(-9223372036854775807 - 1) - 1)
    h: i32 = u.hp
    h += 1
    print(h, f32(1e-50), f32(3.4e38) * 10.0, f32(0.1) == 0.1, f32(1.0 / 3.0))
    try:
        print(i8(1) << -1)
    except ValueError as e:
        print("ValueError", e)
    try:
        print(u8(5) // u8(0))
    except ZeroDivisionError as e:
        print("ZeroDivisionError", e)
    try:
        print(f32(1e300 * float(len(xs))))
    except OverflowError as e:
        print("OverflowError", e)


if __name__ == "__main__":
    main()
