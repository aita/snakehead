# bytes and bytearrays repeated, and slices stored in place: of as many bytes, of more and fewer, and of the bytearray's own.


def show(b: bytearray) -> None:
    print(len(b), b[:12], b[-5:])


def repeats() -> None:
    for unit in (b"", b"x", b"ab", b"abc", bytes(range(7))):
        for n in (-1, 0, 1, 2, 3, 5, 64, 1000):
            r = unit * n
            print(len(r), r == b"".join([unit] * max(n, 0)), n * unit == r)
            a = bytearray(unit) * n
            print(a == r, len(a))
            c = bytearray(unit)
            c *= n
            print(c == r)
    one = b"one"
    print(one * 1, one * -5)
    try:
        print(len(one * 2**62))
    except OverflowError as e:
        print("OverflowError", e)
    try:
        print(len(one * 2**59))
    except MemoryError:
        print("MemoryError")


def stores() -> None:
    buf = bytearray(30)
    buf[:] = bytes((1, 2, 3)) * 10
    show(buf)
    buf[3:6] = b"abc"
    show(buf)
    buf[0:0] = b""
    buf[2:4] = b"longer"
    show(buf)
    buf[2:10] = b"s"
    show(buf)
    buf[1:9] = buf[0:8]
    show(buf)
    buf[:] = buf
    view = memoryview(buf)
    buf[2:10] = view[0:8]
    show(buf)
    buf[0:8] = view[2:10]
    show(buf)
    view.release()
    buf[5:2] = b"in"
    show(buf)
    buf[::2] = buf[1::2] + b"!" * (len(buf) % 2)
    show(buf)
    own = bytearray(b"0123456789")
    mine = memoryview(own)
    own[::2] = mine[5:]
    mine.release()
    show(own)
    own[2:4] = own
    show(own)
    own[:] = b""
    show(own)


repeats()
stores()
