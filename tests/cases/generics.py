"""Generic functions (def f[T](...)): type parameters inferred at each call from the
arguments, a lambda argument taking its parameter types from earlier arguments, a generic
function calling another with its own type parameter, lists, dicts, tuples and Callables of
type parameters. The last call indexes past the end of a list (IndexError)."""
import sys
from collections.abc import Callable
from dataclasses import dataclass


@dataclass
class Unit:
    name: str
    hp: int


def first[T](xs: list[T]) -> T:
    return xs[0]


def last[T](xs: list[T]) -> T:
    return xs[len(xs) - 1]


def map_list[T, U](xs: list[T], f: Callable[[T], U]) -> list[U]:
    out: list[U] = []
    for x in xs:
        out.append(f(x))
    return out


def keep[T](xs: list[T], test: Callable[[T], bool]) -> list[T]:
    out: list[T] = []
    for x in xs:
        if test(x):
            out.append(x)
    return out


def swap[A, B](p: tuple[A, B]) -> tuple[B, A]:
    a, b = p
    return (b, a)


def get_or[K, V](d: dict[K, V], k: K, default: V) -> V:
    if k in d:
        return d[k]
    return default


def repeat[T](x: T, n: int) -> list[T]:
    out: list[T] = []
    for _ in range(n):
        out.append(x)
    return out


def ends[T](xs: list[T]) -> list[T]:
    return [first(xs), last(xs)]


def reversed_copy[T](xs: list[T]) -> list[T]:
    out: list[T] = []
    i = len(xs) - 1
    while i >= 0:
        out.append(xs[i])
        i -= 1
    return out


def main() -> None:
    nums = [3, 1, 4, 1, 5]
    print(first(nums), last(nums), first(["a", "b"]))
    print(map_list(nums, lambda x: x * 10), map_list(nums, lambda x: str(x) + "!"))
    print(map_list(["ab", "cde"], lambda s: len(s)))
    units = [Unit("orc", 3), Unit("elf", 0), Unit("imp", 7)]
    alive = keep(units, lambda u: u.hp > 0)
    print(len(alive), map_list(alive, lambda u: u.name))
    s1, n1 = swap((1, "x"))
    f2, s2 = swap(("y", 2.5))
    print(s1, n1, f2, s2)
    ages = {"ann": 31, "bob": 42}
    print(get_or(ages, "bob", 0), get_or(ages, "cy", -1))
    print(repeat("ha", 3), repeat(0.5, 2))
    print(ends(nums), reversed_copy(nums), reversed_copy(["p", "q"]))
    print(first(map_list(units, lambda u: u.hp)))
    empty: list[int] = []
    print(len(sys.argv), first(keep(nums, lambda x: x > 100)) if len(empty) > 0 else last(empty))


if __name__ == "__main__":
    main()
