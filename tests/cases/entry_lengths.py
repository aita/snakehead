# How long a list is where a function starts (docs/design/program-ranges.md, "Lengths at a call"): the indexes that the
# calls prove, and the ones that something takes the proof from


class Board:
    def __init__(self, n: int) -> None:
        self.cells: list[int] = []
        self.other: list[int] = []
        self.moves = 0
        self.n = n

    # proven: eight at each call, and an index from 0 to 7
    def fill(self) -> int:
        self.cells = [0] * 8
        self.walk(0)
        return sum(self.cells)

    def walk(self, i: int) -> None:
        self.cells[i] += i
        self.moves += 1
        if i == 7:
            return
        self.walk(i + 1)

    # a call that gives a shorter one
    def short(self) -> str:
        self.cells = [1, 2, 3]
        try:
            return str(self.pick(2)) + str(self.pick(3))
        except IndexError as e:
            return f"short: {e}"

    def pick(self, i: int) -> int:
        return self.cells[i]

    # the callee takes items away before it calls on
    def drain(self) -> str:
        self.other = [1, 2, 3, 4]
        try:
            self.take(0)
        except IndexError as e:
            return f"drain: {e} {len(self.other)}"
        return "all"

    def take(self, i: int) -> None:
        self.moves += self.other[3 - i]
        self.other.pop()
        if i < 3:
            self.take(i)

    # another list under the field, by a call between
    def swap(self) -> str:
        self.other = [5, 6, 7]
        self.renew()
        try:
            return str(self.late(2))
        except IndexError as e:
            return f"swap: {e}"

    def renew(self) -> None:
        self.other = [9]

    def late(self, i: int) -> int:
        return self.other[i]


# the same list under two names
class Pair:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs
        self.ys = xs

    def run(self) -> str:
        self.xs = [1, 2, 3, 4]
        self.ys = self.xs
        self.cut()
        try:
            return str(self.last(3))
        except IndexError as e:
            return f"alias: {e}"

    def cut(self) -> None:
        self.ys.clear()

    def last(self, i: int) -> int:
        return self.xs[i]


# lists as arguments
def total(xs: list[int], n: int) -> int:
    out = 0
    for i in range(n):
        out += xs[i]
    return out


def ends(xs: list[int]) -> int:
    return xs[0] * 10 + xs[-1]


def grown(xs: list[int]) -> int:
    xs.append(4)
    return at(xs, 3)


def at(xs: list[int], i: int) -> int:
    return xs[i]


def shrunk(xs: list[int]) -> str:
    try:
        first = xs[2]
        del xs[1:]
        return str(first + xs[2])
    except IndexError as e:
        return f"shrunk: {e}"


def through(xs: list[int], deep: int) -> int:
    return xs[4] if deep == 0 else through(xs, deep - 1)


def halves(xs: list[int]) -> int:
    return halves(xs[: len(xs) // 2]) + xs[1] if len(xs) > 1 else xs[0]


def never(xs: list[int], i: int) -> int:
    return xs[i] + at(xs, i)


# a method that a class below has too: a call may run either
class Base:
    def get(self, xs: list[int]) -> int:
        return xs[3]


class Below(Base):
    def get(self, xs: list[int]) -> int:
        return xs[1]


def of(b: Base, xs: list[int]) -> str:
    try:
        return str(b.get(xs))
    except IndexError as e:
        return f"of: {e}"


# a function that is a value has callers that are not seen
def second(xs: list[int]) -> int:
    return xs[1]


def apply(xs: list[int]) -> str:
    f = second
    try:
        return str(f(xs))
    except IndexError as e:
        return f"apply: {e}"


# a divisor and a count, from what the calls give
def parts(a: int, b: int) -> int:
    return a // b + (a % b << b)


def countdown(n: int, by: int) -> int:
    return 0 if n == 0 else n % by + countdown(n - 1, by)


b = Board(3)
print(b.fill(), b.moves, b.short(), b.drain(), b.swap())
print(Pair([1]).run())
print(total([1, 2, 3], 3), total([1, 2, 3, 4, 5], 2), ends([7]), ends([1, 2, 3]), grown([1, 2, 3]), at([1, 2, 3, 4], 1))
try:
    print(total([1], 2))
except IndexError as e:
    print("total:", e)
print(shrunk([1, 2, 3]), through([1, 2, 3, 4, 5], 6), halves([3, 1, 4, 1, 5, 9, 2, 6]))
print(of(Base(), [1, 2, 3, 4]), of(Below(), [1, 2, 3, 4]), of(Base(), [1, 2]), apply([1, 2]), apply([1]))
print(parts(17, 5), parts(9, 2), countdown(9, 4))
