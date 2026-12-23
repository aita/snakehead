# An __init__ that runs a method where a collection may run although it allocates nothing (a with
# statement, then a print): the new object is in use all the while, whatever form the call has.
# --stress collects at every safe point.
from dataclasses import dataclass, field
from typing import Protocol


class Quiet:
    def __enter__(self) -> None:
        pass

    def __exit__(self, a: object, b: object, c: object) -> None:
        pass


quiet = Quiet()


def step(k: int) -> int:
    with quiet:
        pass
    print("step", k, end="; ")
    return k


class Op:
    def __init__(self, n: int) -> None:
        self.n = n

    def go(self) -> int:
        return step(self.n)

    def __add__(self, x: int) -> int:
        return step(x)

    def __neg__(self) -> int:
        return step(1)

    def __eq__(self, x: object) -> bool:
        return step(2) == 2

    def __hash__(self) -> int:
        return step(3)

    def __lt__(self, x: "Op") -> bool:
        return step(4) == 4

    def __len__(self) -> int:
        return step(5)

    def __contains__(self, x: int) -> bool:
        return step(6) == 6

    def __getitem__(self, x: int) -> int:
        return step(x)

    def __setitem__(self, x: int, v: int) -> None:
        step(v)

    def __str__(self) -> str:
        step(7)
        return "op"

    @property
    def prop(self) -> int:
        return step(8)


class SubOp(Op):
    def go(self) -> int:
        return super().go()


class Enters:
    def __enter__(self) -> int:
        return step(9)

    def __exit__(self, a: object, b: object, c: object) -> None:
        step(10)


class Goes(Protocol):
    def go(self) -> int: ...


def by_type[T: Op](o: T) -> int:
    return o.go()


def by_protocol[T: Goes](o: T) -> int:
    return o.go()


class Inner:
    def __init__(self) -> None:
        self.k = step(11)


@dataclass
class Factory:
    v: Inner = field(default_factory=Inner)


@dataclass
class Post:
    k: int

    def __post_init__(self) -> None:
        step(12)


class Failed(Exception):
    def __init__(self, v: int) -> None:
        super().__init__(v)
        self.v = step(v)


# the call is a statement of its own: super().__init__()
class Base:
    def __init__(self, k: int) -> None:
        self.k = k
        step(13)


class Derived(Base):
    def __init__(self, k: int) -> None:
        super().__init__(k)


class Between(Base):
    pass


class Below(Between):
    def __init__(self, k: int) -> None:
        if k > 0:
            super().__init__(k)
        else:
            super().__init__(-k)


class PostBelow(Post):
    def __init__(self, k: int) -> None:
        super().__init__(k)


class Operators:
    def __init__(self, k: int, o: Op, p: Op) -> None:
        self.k = k
        o + 1
        -o
        o == p
        o < p
        hash(o)
        len(o)
        3 in o
        o[4]
        o[1] = 2
        o.prop


class Calls:
    def __init__(self, k: int, o: Op) -> None:
        self.k = k
        o.go()
        by_type(o)
        by_protocol(o)
        g = o.go
        g()


class Withs:
    def __init__(self, k: int, e: Enters) -> None:
        self.k = k
        with e:
            pass


class Runtime:
    def __init__(self, k: int, o: Op, os: list[Op], ns: list[int]) -> None:
        self.k = k
        print(o in os, os.index(o), min(ns, key=step))
        print(o, f"{o}")


class Makes:
    def __init__(self, k: int) -> None:
        self.k = k
        Factory()
        Post(1)
        try:
            raise Failed(14)
        except Failed as e:
            self.k += e.v


class Control:
    def __init__(self, k: int, o: Op) -> None:
        self.k = k
        try:
            self.k += 1
        finally:
            o.go()
        match o.go():
            case 1:
                self.k += 1
            case _:
                pass


def main() -> None:
    o, p = Op(1), SubOp(2)
    e = Enters()
    # (one after another: what is freed too early is made anew as the next)
    derived = [Derived(i) for i in range(100, 105)]
    print([x.k for x in derived])
    below = [Below(i) for i in range(100, 105)]
    print([x.k for x in below])
    posts = [PostBelow(i) for i in range(100, 105)]
    print([x.k for x in posts])
    operators = [Operators(i, o, p) for i in range(100, 105)]
    print([x.k for x in operators])
    calls = [Calls(i, p) for i in range(100, 105)]
    print([x.k for x in calls])
    withs = [Withs(i, e) for i in range(100, 105)]
    print([x.k for x in withs])
    runtime = [Runtime(i, o, [p, o], [3, 4]) for i in range(100, 105)]
    print([x.k for x in runtime])
    makes = [Makes(i) for i in range(100, 105)]
    print([x.k for x in makes])
    control = [Control(i, o) for i in range(100, 105)]
    print([x.k for x in control])


if __name__ == "__main__":
    main()
