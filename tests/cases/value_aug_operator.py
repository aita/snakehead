"""`a op= b` of a frozen value dataclass is `a = a op b`: a local, a field, an element; and an unsigned
64-bit conversion of a literal past 64 bits, which keeps its low bits."""
from dataclasses import dataclass

from snakehead.types import i64, u64


@dataclass(frozen=True)
class Vec:
    x: float
    y: float

    def __add__(self, o: "Vec") -> "Vec":
        return Vec(self.x + o.x, self.y + o.y)

    def __sub__(self, o: "Vec") -> "Vec":
        return Vec(self.x - o.x, self.y - o.y)

    def __mul__(self, k: float) -> "Vec":
        return Vec(self.x * k, self.y * k)


class Body:
    def __init__(self) -> None:
        self.pos = Vec(0.0, 1.0)
        self.vel = Vec(0.5, -0.25)

    def step(self) -> None:
        self.pos += self.vel * 2.0
        self.vel *= 0.5


def main() -> None:
    a = Vec(1.0, 2.0)
    same = a
    a += Vec(3.0, 4.0)
    a -= Vec(0.5, 0.5)
    a *= 2.0
    print(a, same)
    b = Body()
    for _ in range(3):
        b.step()
    print(b.pos, b.vel)
    vs = [Vec(1.0, 1.0), Vec(2.0, 2.0)]
    vs[1] += vs[0]
    print(vs)
    print(u64(1180591620717411303429), u64(0x1FFFFFFFFFFFFFFFF), u64(2**70 + 5), i64(2**64 + 7))


if __name__ == "__main__":
    main()
