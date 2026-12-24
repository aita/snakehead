"""Assignment expressions in constrained generic functions and methods, each instance with its own reads
held: the old value where a later := of the same expression binds the name."""


def grown[T: (int, float)](x: T) -> T:
    y = x
    y += (y := y * 2)
    return y + (y := y * 3) + y


def joined[T: (int, str)](xs: list[T], start: T) -> T:
    out = start
    for x in xs:
        out = out + (out := out + x) + x
    return out


def pair[T: (int, float), U: (int, str)](x: T, u: U) -> tuple[T, U, T]:
    return (x, u, (x := x + x))


def positive[T: (int, float)](xs: list[T]) -> T:
    total = xs[0]
    if (n := len(xs)) > 1 and (last := xs[n - 1]) > 0:
        total = total + last + (last := total) + last
    return total


class Box[T: (int, float)]:
    def __init__(self, x: T) -> None:
        self.x: T = x + (x := x * 2) + x

    def bump(self, by: T) -> T:
        self.x = by + (by := by + self.x) + by
        return self.x


def main() -> None:
    print(grown(3), grown(1.5))
    print(joined([1, 2, 3], 1), joined(["a", "b"], "-"))
    print(pair(1, 2), pair(0.5, "u"))
    print(positive([1, 2, 3]), positive([0.5, -1.0]), positive([0.5, 2.5]))
    print(Box(1).bump(2), Box(0.5).bump(0.25))


if __name__ == "__main__":
    main()
