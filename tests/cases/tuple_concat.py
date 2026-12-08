"""t + u of fixed tuples: their items joined in order, of any item types.

A pair is a std::pair in the C++ and a two-item result stays a pair (snakehead::tuple_concat);
an empty tuple adds nothing. The result types are fixed tuples, so indexing and printing them
work as before; len() of a fixed tuple is not supported yet."""


def main() -> None:
    p = (1, 2)
    q = (3, 4)
    r = p + q
    print(r, r[0], r[3])
    # one-item and empty operands
    print((1,) + (2, 3), () + (5,), (1, 2) + (), (1,) + (2,), () + ())
    # items of several types
    names = ("a", "b")
    nums = (10, 20, 30)
    print(names + nums, (names + nums)[2], (names + nums)[3])
    # a concatenation of a concatenation, and one in an expression
    print((1,) + (2,) + (3, 4))
    print((p + q)[1], (p + q)[2])
    t = (True, "x")
    print(t + (1.5,), t)


if __name__ == "__main__":
    main()
