"""The errors of a generator's operations are exceptions (SPEC.md 4.3, 7.4): send() of a value
to a generator that has not started (TypeError), resuming one that is running by next(),
send(), throw() or close() (ValueError), a close() answered by a yield (RuntimeError, the
generator still suspended at that yield, as in CPython), throw() into one that has not started;
and what `x = yield v` gives when next() resumed it: None, whatever the send type."""
from collections.abc import Generator


class Point:
    def __init__(self, x: int) -> None:
        self.x = x


def echo() -> Generator[int, int, None]:
    while True:
        x = yield 1
        print("echo got", x)


def words() -> Generator[str, str, None]:
    w = yield "first"
    print("words got", w)
    w = yield "second"
    print("words got", w)


def show(p: Point | None) -> None:
    if p is None:
        print("points got None")
    else:
        print("points got", p.x)


def points() -> Generator[int, Point, None]:
    p = yield 0
    show(p)
    p = yield 1
    show(p)


def either() -> Generator[int, int | str, None]:
    v = yield 0
    print("either got", v)
    v = yield 1
    print("either got", v)


class Holder:
    def __init__(self) -> None:
        self.g: Generator[int, int, None] | None = None


holder = Holder()


def selfish() -> Generator[int, int, None]:
    g = holder.g
    if g is not None:
        try:
            next(g)
        except ValueError as e:
            print("next:", e)
        except StopIteration:
            print("next: stopped")
        try:
            g.send(1)
        except ValueError as e:
            print("send:", e)
        except StopIteration:
            print("send: stopped")
        try:
            g.throw(KeyError("k"))
        except ValueError as e:
            print("throw:", e)
        except (StopIteration, KeyError):
            print("throw: other")
        try:
            g.close()
        except ValueError as e:
            print("close:", e)
    yield 1
    yield 2


def stubborn() -> Generator[int, None, None]:
    n = 0
    while n < 3:
        try:
            yield n
        except GeneratorExit:
            print("ignoring GeneratorExit")
        n += 1


def main() -> None:
    g = echo()
    try:
        g.send(5)
    except TypeError as e:
        print("TypeError:", e)
    g2 = echo()
    print(next(g2))
    print(next(g2))
    print(g2.send(7))
    g2.close()

    w = words()
    print(next(w))
    print(next(w))
    try:
        w.send("third")
    except StopIteration:
        print("words done")

    p = points()
    print(next(p))
    print(next(p))
    try:
        p.send(Point(5))
    except StopIteration:
        print("points done")

    ei = either()
    print(next(ei))
    print(next(ei))
    try:
        ei.send("s")
    except StopIteration:
        print("either done")

    s = selfish()
    holder.g = s
    print(next(s))
    print(next(s))
    try:
        next(s)
    except StopIteration:
        print("selfish done")

    st = stubborn()
    print(next(st))
    try:
        st.close()
    except RuntimeError as err:
        print("RuntimeError:", err)
    print("still running:", next(st))
    try:
        next(st)
    except StopIteration:
        print("stubborn done")

    fresh = echo()
    try:
        fresh.throw(KeyError("thrown"))
    except KeyError as k:
        print("KeyError:", k)
    try:
        next(fresh)
    except StopIteration:
        print("fresh done")


if __name__ == "__main__":
    main()
