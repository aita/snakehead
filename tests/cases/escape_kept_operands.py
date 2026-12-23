# SPDX-License-Identifier: MIT
# Objects that would live in their function's frame but for what keeps them: a KeyError its key,
# an __eq__ or __ne__ its operands, a subclass's __str__ and an Optional's its self.
KEPT: list["Base"] = []


def churn(n: int) -> int:
    xs = [n + i for i in range(20)]
    return sum(xs)


class Base:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, o: object) -> bool:
        if isinstance(o, Base):
            KEPT.append(o)
            return self.n == o.n
        return False

    def __hash__(self) -> int:
        KEPT.append(self)
        return self.n

    def __lt__(self, o: "Base") -> bool:
        KEPT.append(self)
        return self.n < o.n

    def __format__(self, spec: str) -> str:
        KEPT.append(self)
        return "F" + str(self.n)

    def __str__(self) -> str:
        return "S" + str(self.n)

    def name(self) -> str:
        return "base"


class Derived(Base):
    def __str__(self) -> str:
        KEPT.append(self)
        return "D" + str(self.n)

    def name(self) -> str:
        KEPT.append(self)
        return "derived"


def eq() -> bool:
    return Base(5) == Base(6)


def ne() -> bool:
    return Base(5) != Base(61)


def hsh() -> int:
    return hash(Base(7))


def lt() -> bool:
    return True


def fmt() -> str:
    return f"{Base(10)}"


def fmt2() -> str:
    b = Base(11)
    return "%s" % b


def derived_str() -> str:
    b: Base = Derived(12)
    return str(b)


def derived_print() -> None:
    b: Base = Derived(13)
    print(b)


def derived_name() -> str:
    b: Base = Derived(14)
    return b.name()


def optional_str(k: int) -> str:
    b: Derived | None = Derived(15) if k > 0 else None
    return str(b)


def in_list() -> bool:
    xs = [Base(16)]
    return Base(17) in xs


def look_up() -> int:
    d: dict[Base, int] = {}
    return d[Base(20)]


def look_up_twice() -> None:
    d: dict[Base, int] = {}
    k = Base(21)
    d[k] += 1


def remove() -> None:
    s: set[Base] = set()
    s.remove(Base(22))


def key_of(i: int) -> str:
    try:
        if i == 0:
            print(look_up())
        elif i == 1:
            look_up_twice()
        else:
            remove()
    except KeyError as e:
        churn(i)
        k = e.args[0]
        if isinstance(k, Base):
            return f"{k.n} {k.name()}"
    return "none"


def show(i: int) -> None:
    churn(i)
    print(i, [k.n for k in KEPT], [k.name() for k in KEPT[-1:]])


def main() -> None:
    for i in range(12):
        KEPT.clear()
        if i == 0: print(eq())
        elif i == 1: print(ne())
        elif i == 2: print(hsh())
        elif i == 3: print(lt())
        elif i == 4: print(fmt())
        elif i == 5: print(fmt2())
        elif i == 6: print(derived_str())
        elif i == 7: derived_print()
        elif i == 8: print(derived_name())
        elif i == 9: print(optional_str(1))
        elif i == 10: print(in_list())
        show(i)
    print([key_of(i) for i in range(3)])


main()
