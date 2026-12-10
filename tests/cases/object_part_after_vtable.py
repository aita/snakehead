"""The Object part of a class with virtual functions over a base without any:
the C++ object starts with its vtable pointer, then the base, which holds the Object part. With
64-bit fields (an int, a float) the base is 8-aligned, so on a 32-bit target (wasm32), where the
pointer is 4 bytes, it sits at 8, not after the pointer at 4: the runtime gives the Object part
its 8 alignment on every target (snakehead::gc::Object) so that it is always at the same place,
and make() checks it. Each read below goes through that offset: a method's dispatch, repr() of
a dataclass, vars() and getattr() by a computed name (the member tables) and isinstance().
Natively it runs as everywhere; on WebAssembly it is the case that stopped with a fatal error:
`python tests/corpus_test.py --cc wasm` after emsdk_env.sh runs it."""
from dataclasses import dataclass


@dataclass
class Point:
    x: int = 1
    y: float = 0.5


@dataclass
class Labelled(Point):
    label: str = "p"


@dataclass
class Tagged(Labelled):
    # its generated __repr__ overrides Labelled's, called through a Labelled: virtual from
    # Labelled down, while Point, which no call dispatches on, has no vtable
    tag: int = 7


class Skipping(Labelled):
    # an __init__ that sets none of the fields: reads find the class defaults
    def __init__(self) -> None:
        self.extra = 3


class Shape:
    def __init__(self, n: int) -> None:
        self.n = n
        self.w = 1.25

    def area(self) -> float:
        return self.n * self.w


class Square(Shape):
    def area(self) -> float:
        return self.n * self.n * self.w


def names(p: Point) -> list[str]:
    out: list[str] = []
    for k, v in vars(p).items():
        out.append(k)
    return out


def main() -> None:
    kept: list[Labelled] = []
    shapes: list[Shape] = [Shape(0)]
    for i in range(200):
        kept.append(Labelled(i, i * 0.25, "l" + str(i)))
        if i % 3 != 2:
            kept.append(Skipping())
        else:
            kept.append(Tagged(i))
        if i % 2 == 0:
            shapes.append(Square(i))
        else:
            shapes.append(Shape(i))
    print(repr(kept[2]), names(kept[2]), repr(kept[5]), names(Point(4)))
    s = kept[3]
    label = getattr(s, ["label"][0], "?")
    print(repr(s), names(s), label if isinstance(label, str) else "", isinstance(s, Labelled))
    print(sum((sh.area() for sh in shapes), 0.0))
    total = 0
    for p in kept:
        total += p.x if isinstance(p, Labelled) and not isinstance(p, Skipping) else 0
    print(total)


main()
