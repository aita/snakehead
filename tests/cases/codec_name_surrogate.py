"""A codec's or an error handler's name that holds a surrogate: UnicodeEncodeError, before any codec is looked up."""


def tell(data: bytes, text: str, encoding: str, errors: str) -> None:
    try:
        print(text.encode(encoding, errors))
    except ValueError as e:
        print(type(e).__name__, e)
    try:
        print(data.decode(encoding, errors))
    except ValueError as e:
        print(type(e).__name__, e)


def main() -> None:
    tell(b"abc", "abc", "utf-8\udce2\udc80\udc9d", "strict")
    tell(b"abc", "abc", "\ud800", "strict")
    tell(b"abc", "abc", "ascii", "stri\udc80ct")
    tell(b"abc", "abc", "utf\x00-8", "strict")
    tell(b"abc", "abc", "utf-8", "strict")


main()
