"""__traceback__ read, then extended (SPEC.md 4.2, 4.8): an operation's error that jumped
through frames is read (its entries resolved in place), raised again bare through more frames,
read again, and left uncaught: each read and the report show CPython's frames, the first ones
once."""


def inner(xs: list[int], i: int) -> int:
    return xs[i]


def middle(xs: list[int], i: int) -> int:
    return inner(xs, i) + 1


def lines(e: BaseException) -> list[int]:
    out: list[int] = []
    tb = e.__traceback__
    while tb is not None:
        out.append(tb.tb_lineno)
        tb = tb.tb_next
    return out


def first(i: int) -> int:
    try:
        return middle([1, 2, 3], i)
    except IndexError as e:
        print("first read", lines(e))
        raise


def second(i: int) -> int:
    return first(i) * 2


def third(i: int) -> int:
    try:
        return second(i)
    except IndexError as e:
        print("second read", lines(e))
        raise


def main() -> None:
    third(9)


if __name__ == "__main__":
    main()
