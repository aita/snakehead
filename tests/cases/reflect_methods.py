"""Reflection's step 3, methods by name (N1): reflect.method() and reflect.as_method(getattr(o, n))
give a bound method of exactly the signature asked for, as a reflect.MethodN; a field, a property, a
method of another signature, a name the object lacks and a dunder raise as under CPython."""

from snakehead import reflect


class Shape:
    def __init__(self, size: int) -> None:
        self.size = size

    def area(self) -> int:
        return 0

    def scaled(self, k: int) -> int:
        return self.size * k

    def describe(self, prefix: str, n: int) -> str:
        return prefix + str(n * self.size)

    def reset(self) -> None:
        self.size = 0

    @property
    def double(self) -> int:
        return self.size * 2


class Square(Shape):
    def area(self) -> int:
        return self.size * self.size

    def diagonal(self) -> float:
        return self.size * 1.4142


def call0(s: Shape, name: str) -> None:
    try:
        m = reflect.method(s, name, int)
        print(name, m())
    except AttributeError as e:
        print("AttributeError:", e)
    except TypeError as e:
        print("TypeError:", e)


def main() -> None:
    s: Shape = Square(3)
    f: reflect.Method1[int, int] = reflect.method(s, "scaled", int, int)
    print(f(4))
    d = reflect.method(s, "describe", str, str, int)
    print(d("n=", 2))
    for name in ["area", "scaled", "size", "double", "missing", "__init__", "diagonal"]:
        call0(s, name)
    try:
        g = reflect.method(s, "diagonal", float)
        print(g())
    except TypeError as e:
        print("TypeError:", e)
    try:
        reflect.method(Shape(2), "diagonal", float)
    except AttributeError as e:
        print("AttributeError:", e)
    r = reflect.method(s, "reset", None)
    r()
    print(s.size)
    h = reflect.as_method(getattr(s, "scaled"), int, int)
    print(h(5))
    try:
        reflect.as_method(getattr(s, "size"), int)
    except TypeError as e:
        print("TypeError:", e)
    ms: list[reflect.Method0[int]] = [reflect.method(s, n, int) for n in ["area"]]
    print(ms[0]())


if __name__ == "__main__":
    main()
