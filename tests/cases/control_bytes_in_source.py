# Raw control bytes 0x01 and 0x02 inside string literals (review): the source lines
# quoted in the C++ comments keep them as escapes, apart from the marks of an operand on a
# continuation line.


def main() -> None:
    xs = [1, 2]
    print("ab",
          xs[1], [x * 2 for x in xs])
    s = "qr"
    print(len(s))
    print("a1b", [x * 2 for x in xs],
          xs[1])
    print(len("a1b"), ord(""), ord(""))


if __name__ == "__main__":
    main()
