# Lists the slice translates: literals, reading and storing an element (a negative index counts
# from the end; out of range raises IndexError), append, len() and `for x in xs`, which reads the
# list's length afresh at each step as CPython's list iterator does. tests/formal_test.py also
# runs it under the verified interpreter and CPython.


class Box:
    def __init__(self, v: int) -> None:
        self.v = v


def biggest(boxes: list[Box]) -> Box | None:
    best: Box | None = None
    for b in boxes:
        if best is None or b.v > best.v:
            best = b
    return best


def total(xs: list[int]) -> int:
    s = 0
    for x in xs:
        s += x
    return s


def last(xs: list[int]) -> int:
    return xs[-1]


def grow(xs: list[int]) -> None:
    # appending while iterating: the loop sees the new elements, up to the length it stops at
    for x in xs:
        if x < 4:
            xs.append(x + 3)


def names() -> list[str]:
    out: list[str] = []
    for w in ["a", "bb", "ccc"]:
        out.append(w + "!")
    return out


def main() -> None:
    xs = [1, 2, 3]
    print(total(xs), len(xs), last(xs))
    xs[0] = 10
    xs[-1] = 30
    print(xs[0], xs[1], xs[2])
    grow(xs)
    print(len(xs), total(xs))
    b = biggest([Box(3), Box(9), Box(4)])
    if b is not None:
        print(b.v)
    ws = names()
    print(ws[0], ws[2], len(ws))
    try:
        print(xs[100])
    except IndexError:
        print("out of range")
    try:
        xs[-100] = 0
    except LookupError:
        print("store out of range")


if __name__ == "__main__":
    main()
