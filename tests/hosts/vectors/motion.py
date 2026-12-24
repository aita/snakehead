"""Host classes with operators (vectors.hpp): + - * and unary -, the reflected forms, += on names,
fields, items and properties, ==, unpacking. (What lists and dicts make of == is cells.py's.)

Under tests/corpus_test.py --stress every safe point collects: the objects made in the middle of an
expression have to be in roots.
"""
from vectors import Body, Cell, Marker, Row, Track, Vec


def text(v: Vec) -> str:
    return f"({v.x:g}, {v.y:g})"


def garbage(n: int) -> float:
    return float(len([str(i) for i in range(n)]))


def made(x: float) -> Vec:
    garbage(10)
    return Vec(x, x + 1.0)


def longer(v: Vec, w: Vec) -> bool:
    return v.dot(v) > w.dot(w)


class Ship:
    def __init__(self) -> None:
        self.pos = Vec(1.0, 2.0)
        self.vel = Vec(0.5, -0.5)

    def step(self, dt: float) -> None:
        self.pos += self.vel * dt


class Probe(Marker):
    """A script class deriving from a host class with operators, with none of its own."""

    def __init__(self, name: str) -> None:
        super().__init__(7, 3.0, 4.0)
        self.name = name

    def shifted(self, by: Vec) -> Vec:
        return self + by * 2.0


class Lap(Track):
    """Its base's init() makes an object."""

    def __init__(self, laps: int) -> None:
        super().__init__(100.0 * laps)
        self.laps = laps


class Loop(Track):
    def twice(self) -> Vec:
        return self.end() * 2.0


def tracks() -> None:
    laps = [Lap(k) for k in range(1, 4)]
    garbage(5)
    print([text(t.end()) for t in laps], laps[-1].laps, text(Track().end()), text(Loop(3.0).twice()))


def heading() -> None:
    """Properties that may be None, both ways: a pointer, and a std::optional."""
    body = Body(Vec(0.0, 0.0))
    print(body.goal is None, body.cap)
    body.goal = made(2.0) + Vec(1.0, 0.0)
    body.cap = 1.5
    for _ in range(4):
        garbage(5)
        goal, cap = body.goal, body.cap
        if goal is None:
            print("there")
            continue
        step = goal - body.pos
        if cap is not None and step.x > cap:
            step = step * (cap / step.x)
            body.cap = cap * 2.0
        else:
            body.goal = None
        body.pos += step
        print(text(body.pos), body.cap)
    body.cap = None
    print(body.goal is None, body.cap is None)


class Matrix:
    """A class of the script's that a host's vector does not know: v * m asks its __rmul__."""

    def __init__(self, a: float, d: float) -> None:
        self.a = a
        self.d = d

    def __rmul__(self, v: Vec) -> Vec:
        return Vec(v.x * self.a, v.y * self.d)

    def __mul__(self, k: float) -> "Matrix":
        return Matrix(self.a * k, self.d * k)

    def __rtruediv__(self, v: Vec) -> Vec:
        return Vec(v.x / self.a, v.y / self.d)


def mixed() -> None:
    m = Matrix(2.0, 4.0)
    v = Vec(1.0, 2.0)
    print(text(v * m), text(v * (m * 0.5)), text(v / m), text(-v * m + v * 2.0), text(2.0 * (v * m)))
    print(text(made(1.0) * Matrix(garbage(3), 1.0)), text(10.0 - v * m))
    v *= m
    v /= m * 2.0
    print(text(v))
    print(text(Probe("q") * m))


def arithmetic() -> None:
    pos, stick = Vec(1.0, 2.0), Vec(0.5, -1.0)
    speed, dt = 100.0, 0.25
    print(text(pos + stick * speed * dt), text(pos - stick), text(-pos), text(2.0 * pos), text(10.0 - pos))
    print(text(pos), text(stick))
    a, b, c = Vec(1.0, 1.0), Vec(2.0, 3.0), 3.0
    # the temporaries of an expression that makes several, in each place one can stand
    if longer(a + b * c, a) and (a + b * c).x > made(2.0).x:
        print("longer", text(a + b * garbage(4)))
    print(longer(a + b * c, made(1.0) + b * c), text(made(1.0) + made(2.0) * garbage(3) - -made(3.0)))
    print([text(a + b * float(k)) for k in range(4) if (a + b * float(k)).x > 1.0])
    print(sum([(made(float(k)) + b * c).x for k in range(5)], 0.0), max([(k * a - b).y for k in [1.0, 5.0]]))
    total = Vec()
    for k in range(50):
        total = total + made(float(k)) * 0.5
    while (total * 0.5).x > 10.0:
        total = total * 0.5
    print(text(total))


def in_place() -> None:
    v = Vec(1.0, 1.0)
    same = v
    v += Vec(1.0, 0.0)
    v *= 3.0
    v -= Vec(0.0, 1.0)
    print(text(v), text(same))   # another object: `same` keeps the first
    ship = Ship()
    for _ in range(4):
        ship.step(0.5)
    ship.vel *= 2.0
    print(text(ship.pos), text(ship.vel))
    body = Body(Vec(0.0, 0.0))
    for k in range(3):
        body.pos += ship.vel * float(k)   # the getter, +, the setter
        garbage(5)
    print(text(body.pos), body.sets)
    path = [Vec(1.0, 1.0), Vec(2.0, 2.0)]
    path[1] += path[0]
    path[-2] *= 4.0
    print([text(p) for p in path])


def equality() -> None:
    a, b, c = Vec(1.0, 2.0), Vec(1.0, 2.0), Vec(9.0, 9.0)
    print(a == b, a != b, a == c, a != c, a is b, a == a)
    nan = float("nan")
    n = Vec(nan, 0.0)
    print(n == n, n != n)   # __eq__ is asked of an object and itself
    p = Probe("p")
    print(p == Vec(3.0, 4.0), Vec(3.0, 4.0) == p, text(p.shifted(a)), text(-p), p.name)
    body = Body(a)
    prev = body.pos
    print(body.pos == prev)
    body.pos = body.pos + Vec(0.0, 1.0)
    print(body.pos == prev, "moved" if body.pos != prev else "still")
    maybe: Vec | None = a if len("a") == 1 else None
    print(maybe is not None and maybe == b)


def numbers() -> None:
    print(Cell(5, 5) - Cell(1, 2), (Cell(1, 1) + 4).col, hash(Cell(2, 1)), hash(Cell(0, -1)))
    try:
        print((Cell(1, 1) + -1).col)
    except ValueError as e:
        print("ValueError:", e)


def unpacking() -> None:
    x, y = Vec(1.5, 2.5)
    print(x, y)
    body = Body(Vec(3.0, 4.0))
    bx, by = body.pos * 2.0
    print(bx, by)
    x, y = Vec(y, x)
    print(x, y)
    for px, py in [Vec(1.0, 2.0), Vec(3.0, 4.0)]:
        print(px * py, end=" ")
    print([py for _, py in [Vec(1.0, 2.0), Vec(3.0, 4.0)]])
    row = Row()
    a, b, c = row
    print(a.row, b.row, c.row)
    first, *rest = row
    print(first.col, len(rest))
    for n in (2, 5):
        row.resize(n)
        try:
            a, b, c = row
        except ValueError as e:
            print("ValueError:", e)
    print(c.row, list(Vec(5.0, 6.0)), len(Vec()), 6.0 in Vec(5.0, 6.0))


def main() -> None:
    arithmetic()
    in_place()
    equality()
    numbers()
    unpacking()
    tracks()
    heading()
    mixed()


if __name__ == "__main__":
    main()
