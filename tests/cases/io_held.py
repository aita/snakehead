"""Bytes a text file holds back: the "\\r" at the end of a piece and a character cut in two, where they are no text
at the end, what is read after such an error, and readline(0), which reads ahead."""

import os
import tempfile


def show(path: str, data: bytes, sizes: list[int], encoding: str = "utf-8", newline: str | None = None) -> None:
    with open(path, "wb") as f:
        f.write(data)
    print(len(data), sizes, encoding, repr(newline))
    with open(path, encoding=encoding, newline=newline) as t:
        for n in sizes:
            try:
                got = t.readline() if n == -2 else t.readline(0) if n == 0 else t.read(n)
                print(" ", len(got), repr(got[-4:]))
            except UnicodeDecodeError as e:
                print(" ", e, len(e.object))


def main() -> None:
    long = b"x" * 8191
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "held")
        for newline in (None, "", "\n", "\r", "\r\n"):
            show(path, b"abc\r\xe3\x81", [-1, -1, 1], newline=newline)
            show(path, b"abc\r\xe3\x81", [3, -1, -1], newline=newline)
            show(path, b"abc\r\xe3", [4, 1, 1], newline=newline)
            show(path, b"a\r\n\xe3\x81", [-2, -2, -2], newline=newline)
            show(path, b"a\r\r\r", [1, 1, 1, 1, 1], newline=newline)
            show(path, long + b"\r\n\r", [8191, 1, 1, 1, 1], newline=newline)
            show(path, long + b"\r\xe3\x81", [8191, -1, -1], newline=newline)
            show(path, long + b"\r\xe3\x81\x82\r", [-2, 1, 1, 1, 1], newline=newline)
            show(path, long + b"\r\xff\r", [-2, -2, -2, 1], newline=newline)
            show(path, long[:-1] + b"\xe3\x81\x82\r\r\n", [-2, -2, -2, -2], newline=newline)
            show(path, b"ab\ncd\n", [0, 2, 0, -2, 0, -2, 0, -2], newline=newline)
            show(path, b"\xff\xff", [0, 0, 1, -1], newline=newline)
            show(path, b"a\r\xffb", [-1, 1], "ascii", newline)
        show(path, b"\xef\xbb\xbf\r\xe3\x81", [-1, -1], "utf-8-sig")
        show(path, b"\xef\xbb", [-1, -1], "utf-8-sig")
    r, w = os.pipe()
    os.write(w, b"hi\n")
    with open(r) as p:
        print(repr(p.readline(0)))
        os.write(w, b"more\n")
        os.close(w)
        print(repr(p.readline()), repr(p.read()))


main()
