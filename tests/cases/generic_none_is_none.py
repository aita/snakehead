# A None that a type parameter's value is (T an `int | None`, a `C | None`, an `int | str | None`), stored where a `T | None` is,
# is None: Python's union is flat.
from collections.abc import Iterator


class C:
    def __init__(self, n: int) -> None:
        self.n = n


def tested[T](y: T) -> str:
    x: T | None = y
    z = x if x is not None else None
    return f"{x is None} {x is not None} {z is None}"


def matched[T](y: T) -> str:
    x: T | None = y
    match x:
        case None:
            return "none"
        case _:
            return "some"


def first[T](xs: list[T], d: T | None = None) -> T | None:
    for x in xs:
        return x
    return d


def has[T](xs: list[T]) -> bool:
    return first(xs) is not None


def in_list[T](y: T) -> str:
    xs: list[T | None] = [y]
    xs.append(y)
    n = sum(1 for a in xs if a is None)
    return f"{xs[0] is None} {None in xs} {n}"


def in_dict[T](y: T) -> str:
    d: dict[str, T | None] = {"a": y, "b": None}
    n = 0
    for v in d.values():
        if v is None:
            n += 1
    return f"{d['a'] is None} {d.get('a', None) is None} {n}"


def in_tuple[T](y: T) -> str:
    t: tuple[T | None, int] = (y, 1)
    a, _ = t
    return f"{a is None} {t[0] is None}"


def by_next[T](y: T) -> str:
    it = iter([y])
    a = next(it, None)
    b = next(it, None)
    return f"{a is None} {b is None}"


def in_closure[T](y: T) -> str:
    x: T | None = None

    def put(v: T) -> None:
        nonlocal x
        x = v

    a = x is None
    put(y)
    return f"{a} {x is None}"


def none_of[T](*xs: T | None) -> int:
    return sum(1 for x in xs if x is None)


def each[T](y: T) -> Iterator[T | None]:
    yield y
    yield None


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v: T | None = v

    def empty(self) -> bool:
        return self.v is None

    def put(self, v: T) -> bool:
        self.v = v
        return self.v is None


def in_field[T](a: T, b: T) -> str:
    box = Box(a)
    return f"{box.empty()} {box.put(b)} {box.put(a)}"


def shown[T](x: T, y: T) -> None:
    print(tested(x), matched(x), has([x]), in_list(x), in_dict(x), in_tuple(x), in_field(x, y), sep=" | ")
    print("   ", by_next(x), in_closure(x), none_of(x, y), none_of(x, None), [a is None for a in each(x)], sep=" | ")


def told(a: int | None) -> str:
    return "none" if a is None else str(a)


def through_local[T](y: T) -> T:
    # (x is a T after the assignment: read back as one, its None too)
    x: T | None = None
    x = y
    return x


def inner[T](y: T) -> Iterator[T]:
    yield y


def outer[T](y: T) -> Iterator[T | None]:
    yield from inner(y)


def handed_on[T](y: T) -> str:
    return str([a is None for a in outer(y)])


class Lazy[T]:
    def __init__(self, v: T) -> None:
        self.v = v
        self.got: T | None = None

    def get(self) -> T:
        self.got = self.v
        return self.got


def read_back(n: int | None, c: C | None) -> None:
    print(told(through_local(n)), through_local(c) is None, told(Lazy(n).get()), Lazy(C(3)).get().n)
    print(handed_on(n), handed_on(c))

def main() -> None:
    ints: list[int | None] = [None, 0, 4]
    objs: list[C | None] = [None, C(1), None]
    mixed: list[int | str | None] = [None, "", 3]
    for i in range(3):
        shown(ints[i], ints[i - 1])
        shown(objs[i], objs[i - 1])
        shown(mixed[i], mixed[i - 1])
    shown(1, 2)
    shown("a", "")
    print(first(ints), first(ints[1:]), first(mixed[:0]), has(objs))
    print(first(objs) is None, first([C(1)]) is None, first(objs[1:]) is None)
    read_back(None, None)
    read_back(7, C(1))


main()
