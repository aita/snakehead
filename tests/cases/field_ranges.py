# int fields whose every value the compiler proves to be a small int, of 62 bits, are machine integers (Semantic.Field_ranges);
# any other is an int of any size. Each class here has a value at an edge, or a way past it that the proof must see.
import copy
from collections.abc import Callable, Iterator


class Edges:
    """The largest and the smallest small ints fit; one more does not, and is read without a new int."""

    def __init__(self) -> None:
        self.top = 9223372036854775807
        self.low = -(2**63)
        self.past = 9223372036854775807
        self.below = -(2**63)
        self.small = 2**62 - 1
        self.least = -(2**62)
        self.next = 2**62 - 1
        self.last = -(2**62)

    def step(self) -> None:
        self.past = 2**63
        self.below = -(2**63) - 1
        self.next += 1
        self.last -= 1

    def flip(self) -> int:
        return -self.low + self.top


class Turned:
    """abs() and - of the smallest 64-bit int."""

    def __init__(self) -> None:
        self.v = -(2**63)
        self.w = 0

    def turn(self) -> None:
        self.w = abs(self.v)


class Ball:
    """Sums that a clamp brings back."""

    def __init__(self, seed: int) -> None:
        self.x = seed % 500
        self.vx = seed % 300 - 150

    def move(self) -> bool:
        self.x += self.vx
        if self.x > 500:
            self.x = 500
            self.vx = -abs(self.vx)
            return True
        if self.x < 0:
            self.x = 0
            self.vx = abs(self.vx)
            return True
        return False


class Counter:
    """A counter has no bound, wherever it starts."""

    def __init__(self) -> None:
        self.n = 9223372036854775805

    def count(self) -> int:
        self.n += 1
        return self.n


class Stopped(Exception):
    pass


class Halfway:
    """A clamp that a raise, a return, a call or a loop comes before."""

    def __init__(self) -> None:
        self.a = 0
        self.b = 0
        self.c = 0
        self.d = 0
        self.e = 0
        self.seen: list[int] = []

    def raises(self, stop: bool) -> None:
        self.a += 2**61
        if stop:
            raise Stopped
        self.a = min(self.a, 100)

    def divides(self, by: int) -> int:
        self.b += 2**61
        n = 7 // by
        self.b = min(self.b, 100)
        return n

    def returns(self, early: bool) -> int:
        self.c += 2**61
        if early:
            return self.c
        self.c = min(self.c, 100)
        return self.c

    def look(self) -> None:
        self.seen.append(self.d)
        if self.d < 2**65:
            self.d += self.d

    def shows(self) -> None:
        self.d += 2**61
        self.look()
        self.d = min(self.d, 100)

    def loops(self, n: int) -> None:
        for _ in range(n):
            self.e += 2**61
        self.e = min(self.e, 100)


class Pair:
    """Two names of one object."""

    def __init__(self) -> None:
        self.n = 1

    def both(self, other: "Pair") -> None:
        self.n = 2**62
        other.n = 5
        self.n += self.n
        other.n += 2**62
        self.n = min(self.n, 9)
        other.n = min(other.n, 9)

    def twice(self, other: "Pair") -> int:
        if self.n < 100:
            other.n = 2**62
            r = self.n + self.n
            other.n = 1
            return r
        return 0


class Base:
    def __init__(self) -> None:
        self.kept = 3
        self.shared = 3
        self.own = 0

    def change(self) -> None:
        self.kept = (self.kept * 5) & 255

    def around(self) -> int:
        self.own += 1
        self.change()
        self.own = min(self.own, 4)
        return self.own


class Below(Base):
    """A store in a class below is the field's too, and its method runs in the middle of the base's."""

    def change(self) -> None:
        self.shared = 2**70
        self.own *= 2**40


class Operations:
    """Each operation in place, the ones that raise too."""

    def __init__(self) -> None:
        self.v = 1000

    def run(self, k: int) -> None:
        self.v &= 4095
        self.v //= 3
        self.v %= 97
        self.v <<= 5
        self.v ^= 21
        self.v >>= 2
        self.v **= 2
        self.v -= 5000
        self.v %= k

    def shift(self, k: int) -> None:
        self.v = (self.v >> k) & 1023

    def big(self, k: int) -> None:
        self.v = 3
        self.v %= 10**30 + k
        self.v &= 2**80 - 1 if k == 0 else 2**64 - 1
        self.v %= 1000


class Constant:
    """The same with constants: a machine integer after each."""

    def __init__(self) -> None:
        self.v = 1000

    def run(self, up: int) -> int:
        self.v &= 4095
        self.v //= -3
        self.v %= 97
        self.v <<= 5
        self.v ^= 21
        self.v >>= 2
        self.v **= 2
        self.v -= 5000
        self.v *= 2**40
        self.v //= 2**38
        self.v += up % 7
        self.v = -self.v if self.v < 0 else min(self.v, 10**6)
        self.v += self.half() & 7
        self.v = max(self.v % 4001, 3)
        return self.v

    def half(self) -> int:
        self.v = self.v // 2 % 5000
        return self.v


class Late:
    """A field that may be read before it is set."""

    def __init__(self, early: bool) -> None:
        self.first = 1
        if early:
            return
        self.late = 7

    def bump(self) -> int:
        self.late = (self.late + 1) % 100
        self.late += 1
        return self.late


def steps(b: Base) -> Iterator[int]:
    while b.kept != 0:
        b.kept -= 1
        yield b.kept


def adder(b: Pair) -> Callable[[int], int]:
    def add(k: int) -> int:
        b.n = (b.n + k) % 1000
        return b.n

    return add


def attempt(h: Halfway, what: int) -> None:
    try:
        if what == 0:
            h.raises(True)
        elif what == 1:
            h.divides(0)
        else:
            h.returns(True)
    except (Stopped, ZeroDivisionError) as e:
        print(type(e).__name__)


def swapped(e: Edges) -> None:
    e.top, e.low = e.low, e.top


def local(balls: list[Ball]) -> int:
    """The same on an object that a local names."""
    total = 0
    for ball in balls:
        ball.x += 1000
        if ball.x > 500:
            ball.x = 500
        x = ball.x + ball.vx
        if x < 0:
            x = 0
        ball.x = x
        total += ball.x
        ball.x = min(ball.x, 500)
    return total


def main() -> None:
    e = Edges()
    print(e.top, e.low, e.past, e.below, e.small, e.flip(), e.top + 1, e.low - 1, -e.low, abs(e.low), e.top * e.top)
    e.step()
    print(e.small, e.least, e.next, e.last, e.small + 1 == e.next, e.least - 1 == e.last, -e.least, e.small * e.least, abs(e.least))
    print(e.past, e.below, e.past - 1 == e.top, e.top // -1, e.low // -1, e.low % -1, ~e.top, e.top.bit_length())
    swapped(e)
    print(e.top, e.low, [e.top, e.low], {e.top: e.low}, f"{e.top:,} {e.low:x}", str(e.top), hash(e.low), e.low == 2**63 - 1, float(e.top))
    t = Turned()
    t.turn()
    print(t.v, t.w, t.w - 1)
    balls = [Ball(74755 * k) for k in range(5)]
    print([sum([1 if b.move() else 0 for b in balls]) for _ in range(12)], [(b.x, b.vx) for b in balls], local(balls), [b.x for b in balls])
    c = Counter()
    print([c.count() for _ in range(5)])
    h = Halfway()
    for _ in range(6):
        for what in range(3):
            attempt(h, what)
        h.shows()
        h.loops(1)
    print(h.a, h.b, h.c, h.d, h.e, h.seen)
    h.raises(False)
    h.loops(9)
    print(h.a, h.divides(2), h.b, h.returns(False), h.e)
    p, q = Pair(), Pair()
    p.both(q)
    print(p.n, q.n)
    p.both(p)
    print(p.n, p.twice(p), p.twice(q), q.n)
    add = adder(p)
    print([add(k) for k in (1, 998, 2**70)], p.n)
    b, d = Base(), Below()
    print([b.around() for _ in range(6)], b.kept, b.shared, [d.around() for _ in range(3)], d.kept, d.shared, d.own)
    d.kept = 3
    print(list(steps(d)), copy.copy(b).kept, copy.deepcopy(d).shared)
    o = Operations()
    for k in (7, 1000, 2**65, 0):
        try:
            o.run(k)
            print(o.v)
        except ZeroDivisionError as z:
            print("ZeroDivisionError", z, o.v)
    try:
        o.shift(3)
        o.shift(-1)
    except ValueError as v:
        print("ValueError", v, o.v)
    o.big(0)
    print(o.v)
    con = Constant()
    print([con.run(up) for up in (0, 2**64, -(2**64), 5)], con.v)
    late = Late(False)
    print(late.bump(), late.bump())
    try:
        print(Late(True).bump())
    except AttributeError as a:
        print(a)


if __name__ == "__main__":
    main()
