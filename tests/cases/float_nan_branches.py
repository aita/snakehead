"""Branches on a comparison of a float that may be a nan: in an if, an or, an and, a not, a while and
a conditional expression, of a parameter, a field and an element, against itself and a constant."""

BIG = 9223372036.0


class Box:
    def __init__(self, x: float) -> None:
        self.x = x


def kind(x: float) -> str:
    if x != x:
        return "nan"
    if x > BIG or x < -BIG:
        return "out of range"
    return "a number"


def raises(x: float) -> None:
    if x != x:
        raise ValueError("nan")
    if x > BIG or x < -BIG:
        raise OverflowError("range")


def answers(x: float, y: float) -> list[bool]:
    out: list[bool] = []
    if x == x:
        out.append(True)
    else:
        out.append(False)
    out.append(True if x < y else False)
    out.append(True if x <= y else False)
    out.append(True if x > y else False)
    out.append(True if x >= y else False)
    out.append(True if not x < y else False)
    out.append(True if not (x == y or x < y) else False)
    out.append(True if x != y and y == y else False)
    return out


def steps(x: float) -> int:
    n = 0
    while not x > 3.0 and n < 5:
        x += 1.0
        n += 1
    return n


def main() -> None:
    nan = float("nan")
    for x in [0.0, -1e30, 1e30, float("inf"), nan, -nan, float("-inf"), BIG]:
        print(x, kind(x), steps(x))
        b = Box(x)
        if b.x != b.x:
            print("a nan field")
        try:
            raises(x)
        except (ValueError, OverflowError) as e:
            print(type(e).__name__, e)
        for y in [0.0, nan]:
            print(answers(x, y))


if __name__ == "__main__":
    main()
