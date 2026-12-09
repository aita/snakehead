"""The constrained generic shapes that need template parameters left in a combination:
C++ has no partial specialisation of a function or a member template.

- A method's own constrained type parameters on a generic class none of whose parameters is
  constrained (Holder.twice), or with an unconstrained parameter of the method's own too
  (Holder.pair, Plain.mix): each combination is an overload of a hidden member, the constrained
  types concrete and the rest still template parameters, and the method forwards to it.
- A plain generic method on a class whose type parameters are all constrained (Box.bump): each
  combination of the class's is an overload of a hidden member template, told apart by a first
  argument naming the class's type arguments (snakehead::type_args<T>), still a template of the
  method's own parameters (MSVC's module form linked no explicit specialisation of it).
- A generator with only some type parameters constrained (doubles): each combination is a
  partial specialisation of the generator's class template.

Calls stay as they are in every case."""

from collections.abc import Iterator


class Holder[A]:
    def __init__(self, a: A) -> None:
        self.a = a

    def twice[U: (int, float)](self, x: U) -> U:
        return x * 2

    def pair[U: (int, float), V](self, x: U, v: V, n: int = 1) -> U:
        print(len([self.a, self.a]), len([v]))
        return x * 2 + n


class Plain:
    def mix[U: (int, float), V](self, x: U, v: V) -> U:
        print(len([v, v, v]))
        return x + 1


class Box[T: (int, float)]:
    def __init__(self, x: T) -> None:
        self.x: T = x * 2

    def bump[U](self, u: U) -> T:
        self.x = self.x + 1
        print(len([u]))
        return self.x * 2


def doubles[T: (int, float), U](x: T, y: U) -> Iterator[T]:
    print(len([y, y]))
    yield x * 2
    yield x * 3


def main() -> None:
    h = Holder("x")
    print(h.twice(5), h.twice(1.5))
    print(h.pair(2, "v"), h.pair(0.5, 3, n=4))
    print(Plain().mix(3, [1]), Plain().mix(2.5, "s"))
    b = Box(3)
    print(b.bump("a"))
    c = Box(1.5)
    print(c.bump(7), c.bump([1.0]))
    for v in doubles(2, "a"):
        print(v)
    for w in doubles(1.5, 3):
        print(w)


if __name__ == "__main__":
    main()
