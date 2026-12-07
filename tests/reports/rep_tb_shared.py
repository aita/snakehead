"""One traceback in two exceptions (SPEC.md 4.2, 4.8): an operation's error that jumped through
frames, with_traceback() giving its entries to another exception before either was read, then
raised from the first: the report shows each exception's frames as CPython does, the shared
entries resolved once."""


class Wrapped(Exception):
    pass


def inner(d: dict[str, int], k: str) -> int:
    return d[k]


def middle(d: dict[str, int], k: str) -> int:
    return inner(d, k) + 1


def lines(e: BaseException) -> list[int]:
    out: list[int] = []
    tb = e.__traceback__
    while tb is not None:
        out.append(tb.tb_lineno)
        tb = tb.tb_next
    return out


def convert(k: str) -> int:
    try:
        return middle({}, k)
    except KeyError as e:
        w = Wrapped("wrapped").with_traceback(e.__traceback__)
        print("wrapped", lines(w))
        print("original", lines(e))
        raise w from e


def outer(k: str) -> int:
    return convert(k)


def main() -> None:
    try:
        outer("a")
    except Wrapped as w:
        print("caught", lines(w))
        raise


if __name__ == "__main__":
    main()
