"""print() and replace() at a module's top: each argument is read before a later one, or the text
of an earlier one, assigns the module variable it reads."""

from dataclasses import dataclass, replace


class P:
    def __str__(self) -> str:
        return f"P{n}"


@dataclass
class D:
    a: int
    b: int


n = 0
d = D(1, 2)


class Q:
    @property
    def v(self) -> int:
        global d
        d = D(5, 6)
        return 9


def side() -> str:
    global n
    n += 1
    return "-"


q = Q()
print(P(), n, sep=side())
print(n, P(), sep=side())
print(replace(d, a=q.v), d)
if n > 0:
    m = 4
    print(P(), m, n, side(), P())
for i in range(2):
    print(P(), i, n, side())
print(P(), n, side())
