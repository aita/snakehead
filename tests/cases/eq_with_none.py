from dataclasses import dataclass


@dataclass
class A:
    x: int


class P:
    pass


def get(k: int) -> A | None:
    return A(1) if k else None


def getp(k: int) -> P | None:
    return P() if k else None


def main() -> None:
    a = A(1)
    p = P()
    for k in range(2):
        o = get(k)
        q = getp(k)
        print(a == o, o == a, o == None, o != None, None == o, a != o, o == o)
        print(p == q, q == p, q == None, None != q)
        xs: list[A | None] = [o, None]
        print(None in xs, xs.count(None), a in xs, xs.index(None))


main()
