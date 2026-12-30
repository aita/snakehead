# expect: IndexError: index out of bounds on dimension 1
# expect-line: 48
# mypy: disable-error-code="comparison-overlap"
"""A bytearray changes its length under its views, which follow it, as PyPy's do (CPython raises BufferError)."""


def check(what: str, ok: bool) -> None:
    if not ok:
        raise RuntimeError(what)


def main() -> None:
    a = bytearray(b"abcdefgh")
    whole = memoryview(a)
    part = whole[2:6]
    a.append(1)
    check("grown", len(whole) == 9 and whole[8] == 1 and len(part) == 4)
    a.extend(bytes(100_000))  # (its bytes move)
    check("moved", len(whole) == 100_009 and part.tobytes() == b"cdef")
    part[0] = 90
    whole[1] = 89
    check("written", a[:4] == b"aYZd" and whole[:3] == b"aYZ")
    whole[4:6] = b"--"
    check("a part written", a[:8] == b"aYZd--gh")

    del a[4:]
    check("shorter", len(whole) == 4 and len(part) == 2 and part.tolist() == [90, 100] and part[-1] == 100)
    check("all parts", list(part) == [90, 100] and whole[3:].hex() == "64" and whole[5:].tobytes() == b"")
    a.extend(b"1234")
    check("longer again", part == b"Zd12")

    walked: list[int] = []
    for x in memoryview(a):
        walked.append(x)
        if x == 90:
            a.clear()
    check("emptied in a loop", walked == [97, 89, 90] and len(part) == 0 and len(whole) == 0)
    a += b"new"
    check("filled", whole == b"new" and part == b"w")

    ro = whole.toreadonly()
    a[0] = 78
    check("read only", ro.tobytes() == b"New")
    with memoryview(a) as v:
        a.pop()
        check("in a with", v == b"Ne")
    check("the end", a == b"Ne" and part == b"")
    part[0] = 1


main()
