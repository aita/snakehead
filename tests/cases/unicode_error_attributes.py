"""UnicodeDecodeError's and UnicodeEncodeError's own attributes (encoding, object, start, end,
reason) as the codec that raised them sets them (print() to stdout too), or a constructor's five
arguments, as CPython's."""


def main() -> None:
    try:
        b"\xff".decode("utf-8")
    except UnicodeDecodeError as e:
        print(e.start, e.end, e.reason, e.encoding, e.object)
    try:
        b"ab\xc3".decode()
    except UnicodeDecodeError as e:
        print(e.start, e.end, e.reason, e.object, len(e.object), e)
    try:
        b"ok\x80\x81".decode("ascii")
    except UnicodeDecodeError as e:
        print(e.encoding, e.start, e.end, e.reason)
    try:
        "\xe9".encode("ascii")
    except UnicodeEncodeError as e:
        print(e.start, e.end, e.reason, e.encoding, e.object)
    try:
        "a\u20ac\u20acb".encode("latin-1")
    except UnicodeError as e:
        print(e)
        if isinstance(e, UnicodeEncodeError):
            print(e.start, e.end, e.object, e.object[e.start:e.end])
    try:
        print("ab" + chr(0xD800) + chr(0xDC00) + "c")
    except UnicodeEncodeError as e:
        print(e.encoding, e.start, e.end, e.reason, len(e.object))
    try:
        raise UnicodeEncodeError("ascii", "xé", 1, 2, "made here")
    except UnicodeEncodeError as e:
        print(e.encoding, e.start, e.end, e.reason, e.object)


main()
