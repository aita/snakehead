# A fault in an argument on a continuation line of a call is reported at that line, as CPython
# reports it, with every toolchain: the argument is a value the callee's parameter is made from
# (an element read, inlined; GCC gives that the line where the call starts unless the lowering
# writes it through snakehead::line_arg).


def join(a: str, b: str) -> str:
    return a + b


def total(a: int, b: int) -> int:
    return a + b


def pick(xs: list[str], i: int) -> str:
    return join(xs[0],
                xs[i])


def main() -> None:
    try:
        print(total(1,
                    [1, 2][5]))
    except IndexError as e:
        print("caught", e)
    print(pick(["a", "b"],
               1))
    print(pick(["a", "b"], 7))


if __name__ == "__main__":
    main()
