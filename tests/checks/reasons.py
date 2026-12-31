"""`snakehead check --report=bounds`: each list index that keeps its bounds check, with why. The
proven ones (pairs, steps, backwards, reversed, stores) are counted, not listed; a list field
(Group.total) keeps its check for the races."""
import sys


class Body:
    def __init__(self, mass: float) -> None:
        self.mass = mass


class Group:
    def __init__(self) -> None:
        self.items: list[int] = [1, 2, 3]

    def total(self) -> int:
        t = 0
        for i in range(len(self.items)):
            t += self.items[i]  # a field: R2 (kept: another thread may resize it)
        return t


class FieldKeeper:
    def __init__(self) -> None:
        self.items: list[int] = [1, 2, 3]

    def shrink(self) -> None:
        self.items.pop()

    def kept(self, other: "FieldKeeper", shorter: list[int]) -> int:
        t = 0
        for i in range(len(self.items)):
            self.shrink()
            t += self.items[i]  # a call in the loop
        for i in range(len(self.items)):
            self.items = shorter
            t += self.items[i]  # a store to the field
        for i in range(len(self.items)):
            other.items = shorter
            t += self.items[i]  # a store through another receiver
        return t


def reassigned(first: Group, second: Group) -> int:
    t = 0
    for i in range(len(first.items)):
        first = second
        t += first.items[i]  # the local holding the field is assigned
    return t


def pairs(bodies: list[Body]) -> float:
    e = 0.0
    n = len(bodies)
    for i in range(n):
        b = bodies[i]
        for j in range(i + 1, n):
            e += b.mass * bodies[j].mass
    return e


def proven(xs: list[int]) -> int:
    t = 0
    for i in range(len(xs) - 1):
        t += xs[i + 1] - xs[i]
        xs[i] = t
    for k in range(len(xs) - 1, -1, -1):
        t += xs[k]
    for m in reversed(range(1, len(xs))):
        t += xs[m - 1]
    return t


def shrink(ys: list[int]) -> None:
    ys.pop()


def kept(xs: list[int], ys: list[int], flag: bool) -> int:
    t = 0
    for i in range(len(xs)):
        t += xs[i + 1]  # may reach len(xs)
        t += ys[i]  # another list's length
    for i in range(-1, len(xs)):
        t += xs[i]  # negative
    for i in range(0, len(xs), 2):
        t += xs[i]  # step
    for i in range(len(xs)):
        shrink(xs)
        t += xs[i]  # a call
    n = len(xs)
    xs.append(1)
    for i in range(n):
        t += xs[i]  # the alias no longer holds
    m = len(xs)
    if flag:
        m = 0
    for i in range(m):
        t += xs[i]  # m is assigned twice
    for i in range(len(xs)):
        t += xs[i]
        xs = ys  # the list is assigned
    k = 0
    for i in range(len(xs)):
        k = i
    t += xs[k]  # not a counter
    t += xs[0] + xs[t]  # constants, other ints
    return t


def counter_escapes(xs: list[int]) -> int:
    t = 0
    i = 0
    for i in range(len(xs)):
        t += xs[i]  # i is assigned before its loop: not a plain counter
    return t + i


def main() -> None:
    print(pairs([Body(1.0), Body(2.0)]), proven([1, 2, 3]), Group().total())
    print(counter_escapes([1, 2]))
    if len(sys.argv) > 9:
        print(kept([1, 2], [3], False))  # for the report only: its first loop raises IndexError
        print(FieldKeeper().kept(FieldKeeper(), [1]))  # for the report only
        print(reassigned(Group(), Group()))  # for the report only


if __name__ == "__main__":
    main()
