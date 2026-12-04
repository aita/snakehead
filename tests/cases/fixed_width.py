"""Fixed-width types (snakehead.i32, snakehead.f32...): fields, list elements, locals,
parameters and results have the width. Storing an int or a float is explicit, i32(x); the
integer types keep x modulo their width and keep their type through arithmetic (u8 + int is a
u8, wrapping), f32 rounds to the nearest float32 and its arithmetic gives a float. wrap_*()
are the same as the types. The last line wraps an i32."""
import sys
from dataclasses import dataclass
from typing import Final

from snakehead import f32, f64, i8, i16, i32, i64, u8, u16, u32, wrap_i8, wrap_i32, wrap_u8, wrap_u16

LIMIT: Final = i32(1000)


@dataclass
class Pixel:
    r: u8
    g: u8
    b: u8
    alpha: f32 = f32(1.0)


@dataclass(frozen=True)
class Cell:
    x: i16
    y: i16


class Unit:
    def __init__(self, hp: int) -> None:
        self.hp = i32(hp)
        self.speed: f32 = f32(0.1)
        self.mass = f64(2.5)

    def hit(self, damage: int) -> None:
        left = self.hp - damage
        self.hp = i32(left) if left > 0 else i32(0)


def channel(v: u8, by: int) -> u8:
    s = int(v) + by   # a plain int, clamped below (v + by would wrap)
    return u8(s if s < 255 else 255)


def brighter(p: Pixel, by: int) -> Pixel:
    return Pixel(channel(p.r, by), channel(p.g, by), channel(p.b, by), p.alpha)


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
    print(u.hp, u.speed, u.mass, u.hp * 2 + 1, u.hp / 4, LIMIT - u.hp)
    p = brighter(Pixel(u8(250), u8(10), u8(0)), 10)
    print(p, p.r + p.g, p.alpha)
    c = Cell(i16(-3), i16(4))
    print(c.x * c.y, c.x, c.y)
    xs: list[i32] = [i32(1), i32(-2), i32(30000)]
    xs.append(i32(len(xs)))
    xs[0] = i32(xs[0] + 100)
    print(xs, total(xs), len(xs))
    print(halve(u16(65535)), big(3), i8(-128), u32(4000000000) + 1)
    print(wrap_u8(300), wrap_i8(200), wrap_i32(2147483648), wrap_u16(-1))
    h: i32 = u.hp
    h = i32(h + 1)
    print(h, f32(1e-50), f32(3.4e38) * 10.0, f32(0.1) == 0.1)
    floats = [f32(0.5), f32(1.0 / 3.0)]
    print(floats, floats[1] * 3.0)
    print(i32(2147483647 + len(sys.argv)))


if __name__ == "__main__":
    main()
