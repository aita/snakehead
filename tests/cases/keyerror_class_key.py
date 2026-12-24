"""str(e) and repr(e) of the KeyError of a key that is a frozen dataclass (alone, in a tuple, of a
union), and of a u64 key."""

from dataclasses import dataclass

from snakehead.types import u64


@dataclass(frozen=True)
class A:
    x: int


@dataclass(frozen=True)
class B:
    y: str


def classes() -> None:
    u: dict[A | B, int] = {}
    d: dict[A, int] = {}
    t: dict[tuple[A, int], int] = {}
    s: set[A] = set()
    for i in range(5):
        try:
            if i == 0:
                print(u[A(9)])
            elif i == 1:
                print(u.pop(B("q")))
            elif i == 2:
                print(d[A(3)])
            elif i == 3:
                print(t[(A(3), 1)])
            else:
                s.remove(A(5))
        except KeyError as e:
            print(e, repr(e), len(e.args))


def fixed(m: u64, k: dict[int, int]) -> None:
    try:
        print(k[m])
    except KeyError as e:
        print(e, repr(e), len(e.args))


def main() -> None:
    classes()
    fixed(u64(12), {})


if __name__ == "__main__":
    main()
