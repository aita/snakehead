# The runtime's own functions called with a program's objects: a function of the program's with the same name is not taken for them.


class Holder:
    def __init__(self, n: int) -> None:
        self.n = n


kept: list[Holder] = []


def made(n: int) -> Holder:
    h = Holder(n)
    kept.append(h)
    h.n += 1
    return h


def held(h: Holder) -> None:
    other = made(h.n)
    third = made(other.n)
    print(h.n, other.n, third.n)


def root_each(h: Holder) -> list[Holder]:
    return [made(h.n + i) for i in range(3)]


def step_with(h: Holder) -> int:
    a = root_each(h)
    b = root_each(a[0])
    return a[1].n + b[2].n + h.n


holder = Holder(5)
held(holder)
print(step_with(holder))
kept[0].n += 1
print([h.n for h in kept])
