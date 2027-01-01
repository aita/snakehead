# snakehead: mode=python
"""A codec's or an error handler's name that holds a surrogate: UnicodeEncodeError, before any codec is looked up."""


def tell(data, text, encoding, errors):
    try:
        print(text.encode(encoding, errors))
    except ValueError as e:
        print(type(e).__name__, e)
    try:
        print(data.decode(encoding, errors))
    except ValueError as e:
        print(type(e).__name__, e)


def main():
    tell(b"abc", "abc", "utf-8\udce2\udc80\udc9d", "strict")
    tell(b"abc", "abc", "\ud800", "strict")
    tell(b"abc", "abc", "ascii", "stri\udc80ct")
    tell(b"abc", "abc", "utf\x00-8", "strict")
    tell(b"abc", "abc", "utf-8", "strict")


main()

for f in [str, bytes, bytearray]:
    try:
        print(f("abc" if f is not str else b"abc", "utf-8\udc80"))
    except ValueError as e:
        print(type(e).__name__, e)
