# SPDX-License-Identifier: MIT
"""Lists of fixed-width types in the VM: a list[u8] keeps one byte an element, a list[f32]
four (the image names the storage kind of each list type); indexing, slicing, in, index(),
count(), * and +, reverse, ==, iteration and IndexError as for any list."""
from snakehead import f32, i8, i16, i32, u8, u16, u32, wrap_u8


def build(n: int) -> list[u8]:
    out: list[u8] = []
    for i in range(n):
        out.append(wrap_u8(i * 37))
    return out


def main() -> None:
    a = build(10)
    print(a, len(a), a[3], a[-1])
    a[0] = u8(255)
    a[1] = u8(int(a[0]) + 2)
    print(a[:4], u8(255) in a, a.index(u8(255)), a.count(u8(0)))
    b: list[i8] = [i8(-128), i8(127), i8(0)]
    b.append(i8(-1))
    print(b, int(b[0]) - 1)
    c: list[i16] = [i16(-30000), i16(30000)]
    d: list[u16] = [u16(65535)] * 3
    e: list[i32] = [i32(-2147483648), i32(2147483647)]
    f: list[u32] = [u32(4294967295), u32(0)]
    g: list[f32] = [f32(0.1), f32(1.5), f32(3.0e38)]
    print(c, d, e, f, g)
    h = [u16(x) for x in range(5)]
    h.reverse()
    print(h, h + [u16(9)], h * 2, h == [u16(4), u16(3), u16(2), u16(1), u16(0)])
    print(bytes([int(x) for x in a[:5]]), bytearray([int(x) for x in a[2:4]]))
    for x in g:
        print(x * f32(2.0))
    try:
        print(a[100])
    except IndexError as ex:
        print("IndexError", ex)
    big: list[u8] = [u8(1)] * 100000
    print(len(big), big[99999])
    print([int(z) + 1 for z in a[:3]], [x for x in g if x > f32(1.0)])


main()
