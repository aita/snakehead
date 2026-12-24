"""a, b = xs of a list or a tuple[T, ...], whose length is known when the program runs."""


def pair(s: str) -> tuple[str, ...]:
    return tuple(s.split("="))


class Point:
    def __init__(self, text: str) -> None:
        self.x, self.y = text.split(",")


def main() -> None:
    a, b = "x y".split()
    print(a, b)
    k, v = pair("key=value")
    print(k, v)
    p = Point("1,2")
    print(p.x + p.y)
    one, two, three = [n * n for n in range(1, 4)]
    print(one + two + three)
    a, b = b, a
    print(a, b)
    for left, right in [["a", "b"], ["c", "d"]]:
        print(left + right)
    print([x + y for x, y in [pair("1=2"), pair("3=4")]])
    print({name: value for name, value in [line.split(":") for line in ["p:1", "q:2"]]})
    x, (y, z) = "head", ["t1", "t2"]
    print(x, y, z)
    for text in ["1", "1,2", "1,2,3"]:
        try:
            i, j = text.split(",")
            print(i, j)
        except ValueError as e:
            print(e)
        try:
            i, j = tuple(text.split(","))
            print(i, j)
        except ValueError as e:
            print(e)
    try:
        print([m + n for m, n in [[1, 2], [3]]])
    except ValueError as e:
        print(e)


if __name__ == "__main__":
    main()
