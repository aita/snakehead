# A fault in an operand on a continuation line of its statement is reported at that line, as
# CPython reports it: the operations on a statement's later lines have lines of their own
# in the source map.


def pick(xs: list[int], i: int) -> int:
    return (xs[0] +
            xs[1] +
            xs[i])


def main() -> None:
    xs = [1, 2, 3]
    a = 1
    b = 2
    print("start",
          xs[2],
          a // b)
    print(pick(xs,
               2))
    print(pick(xs, 7))


if __name__ == "__main__":
    main()
