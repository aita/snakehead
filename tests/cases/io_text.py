"""Text files: encodings, error handlers, line ends, positions, and what they raise."""

import io
import os
import sys
from typing import IO, TextIO

PATH = "build/io_text.tmp"


def fails(what: str, e: BaseException) -> None:
    print(what, type(e).__name__, e)


def put(data: bytes) -> None:
    with open(PATH, "wb") as f:
        f.write(data)


def got() -> bytes:
    with open(PATH, "rb") as f:
        return f.read()


def writing() -> None:
    with open(PATH, "w", encoding="utf-8") as f:
        print(f, f.mode, f.encoding, f.errors, f.name, f.readable(), f.writable(), f.seekable(), f.isatty(), f.line_buffering)
        print(f.write("héllo\nwörld\n"), f.tell(), f.write(""), f.write("€"), f.tell())
        f.writelines(["one\n", "two\n"])
        print(1, "a", [1.5, 2.5], file=f)
        print("x", "y", sep="", end="|", file=f)
        print(file=f)
        try:
            f.read()
        except OSError as e:
            fails("read", e)
        try:
            f.readline()
        except OSError as e:
            fails("readline", e)
        try:
            f.write("ok" + chr(0xD800))
        except UnicodeEncodeError as e:
            fails("surrogate", e)
        print(f.seek(0, 2), f.closed)
    print(f.closed, got())
    f.close()
    for what in ("write", "read", "flush", "tell", "readable", "with", "iterate"):
        try:
            if what == "write":
                f.write("x")
            elif what == "read":
                f.read()
            elif what == "flush":
                f.flush()
            elif what == "tell":
                f.tell()
            elif what == "readable":
                f.readable()
            elif what == "with":
                with f:
                    pass
            else:
                for line in f:
                    print(line)
        except ValueError as e:
            fails(what, e)
    with open(PATH, "a") as f:
        print(f.tell() > 0, f.write("end\n"))
    with open(PATH, "w", newline="\r\n") as f:
        print(f.write("a\nb\r\nc"), f.tell())
    print(got())
    with open(PATH, "w", newline="\r") as f:
        f.write("a\nb\n")
    print(got())
    with open(PATH, "w", newline="") as f:
        f.write("a\nb\r\n")
    print(got())


def encodings() -> None:
    for encoding, errors in [("latin-1", "strict"), ("ascii", "replace"), ("ascii", "backslashreplace"), ("utf-8-sig", "strict"),
                             ("UTF8", "ignore"), ("ascii", "ignore"), ("utf-8", "surrogateescape")]:
        with open(PATH, "w", encoding=encoding, errors=errors) as f:
            f.write("né\n")
            f.write("2é")
        print(encoding, errors, got())
        with open(PATH, encoding=encoding, errors=errors) as f:
            print(repr(f.read()), f.encoding, f.errors)
    put(b"\xef\xbb\xbfmark\nnext")
    with open(PATH, encoding="utf-8-sig") as f:
        print(repr(f.readline()), f.tell(), repr(f.read()), f.seek(0), repr(f.read(2)))
    with open(PATH, encoding="utf-8") as f:
        print(repr(f.readline()))
    with open(PATH, "a", encoding="utf-8-sig") as f:
        f.write("!")
    print(got())
    put(b"ok\nbad \xff here\n")
    with open(PATH) as f:
        try:
            print(f.read())
        except UnicodeDecodeError as e:
            fails("decode", e)
    with open(PATH, encoding="ascii") as f:
        try:
            print(f.readline())
        except UnicodeDecodeError as e:
            fails("decode", e)
    with open(PATH, errors="replace") as f:
        print(f.readlines())
    with open(PATH, "rb") as b, io.TextIOWrapper(b, errors="surrogateescape") as f:
        print([ord(c) for c in f.read()])
    for encoding in ("nope", "utf-8"):
        try:
            open(PATH, encoding=encoding, newline="x")
        except (LookupError, ValueError) as e:
            fails(encoding, e)
    try:
        open(PATH, encoding="nope")
    except LookupError as e:
        fails("nope", e)
    try:
        open(PATH, buffering=0)
    except ValueError as e:
        fails("unbuffered", e)
    put(b"cut \xe2\x82")
    with open(PATH) as f:
        try:
            print(f.read())
        except UnicodeDecodeError as e:
            fails("cut", e)


def line_ends() -> None:
    put(b"a\r\nb\rc\nd\r\n\r\ne\r")
    for newline in (None, "", "\n", "\r", "\r\n"):
        with open(PATH, newline=newline) as f:
            lines = f.readlines()
        with open(PATH, newline=newline) as f:
            print(repr(newline), lines, repr(f.read()), f.seek(0), repr(f.read(3)), repr(f.readline()), repr(f.readline(1)), repr(f.readline(20)))
        with open(PATH, newline=newline) as f:
            print([repr(f.readline(2)) for _ in range(9)])
    put(b"one\r\n")
    with open(PATH) as f:
        print(f.newlines, f.read(), repr(f.newlines))
    # line ends and characters cut by the pieces that are read
    text = "x" * 8191 + "\r\n" + "é" * 4096 + "\r" + "€" * 2731 + "\n" + "y" * 20000
    for newline in (None, "", "\r\n"):
        with open(PATH, "w", encoding="utf-8", newline="") as f:
            f.write(text)
        with open(PATH, encoding="utf-8", newline=newline) as f:
            print([len(line) for line in f])
        with open(PATH, encoding="utf-8", newline=newline) as f:
            n = 0
            part = f.read(1000)
            while part:
                n += len(part)
                part = f.read(1000)
            print(n)


def positions() -> None:
    put("héllo\nwörld\n€uro\nlast".encode())
    with open(PATH, encoding="utf-8") as f:
        print(f.tell(), f.read(2), f.tell(), repr(f.readline()), f.tell(), f.read(1), f.tell())
        at = f.tell()
        rest = f.read()
        print(f.tell(), f.seek(at), f.read() == rest, f.seek(0, 1) == f.tell(), f.seek(0, 2), repr(f.read()))
        f.seek(0)
        for line in f:
            try:
                f.tell()
            except OSError as e:
                fails("tell", e)
            break
        f.seek(7)
        print(repr(f.readline()), f.tell())
        for offset, whence in [(3, 1), (3, 2), (-1, 0), (0, 5)]:
            try:
                f.seek(offset, whence)
            except (OSError, ValueError) as e:
                fails("seek", e)
        try:
            f.write("x")
        except OSError as e:
            fails("write", e)
        f.seek(0)
        print(next(f), next(f, "none"), f.readlines(1), f.readlines(), next(f, "none"))
    put(b"a\r\nb\r\nc\n")
    with open(PATH) as f:
        print([(f.read(1), f.tell()) for _ in range(6)])
    with open(PATH, "r+") as f:
        print(repr(f.readline()), f.tell(), f.seek(0, 2), f.write("new\n"), f.seek(0), repr(f.read()), f.truncate(3), f.seek(0), repr(f.read()))
    with open(PATH, "w+") as f:
        print(f.write("0123456789"), f.seek(4), f.read(2), f.tell(), f.truncate(), f.seek(0), f.read())
    with open(PATH, "a+") as f:
        print(f.tell(), f.write("é"), f.tell(), f.seek(0), f.read())
    with open(PATH, "x" if PATH == "" else "r") as f:
        print(f.read(0) == "", f.read(-1), f.read(3) == "")


def memory() -> None:
    s = io.StringIO("line 1\nline 2\nrest")
    print(s.read(3), s.tell(), repr(s.readline()), s.readlines(), s.seek(2), s.write("XY"), repr(s.getvalue()), s.tell(), s.seek(0, 2), s.write("!"))
    print(s.truncate(4), s.tell(), repr(s.getvalue()), s.write("far"), repr(s.getvalue()), s.closed, s.readable(), s.writable(), s.seekable())
    t = io.StringIO()
    for i in range(5):
        print("item", i, sep="=", file=t)
    print(repr(t.getvalue()), t.seek(5), repr(t.read(4)), [x for x in t], repr(t.read()))
    for newline in (None, "", "\n", "\r", "\r\n"):
        u = io.StringIO("a\r\nb\rc\nd", newline=newline)
        print(repr(newline), repr(u.getvalue()), u.readlines(), u.write("\n"), repr(u.getvalue()))
    try:
        s.seek(-1)
    except ValueError as e:
        fails("seek", e)
    try:
        s.seek(1, 1)
    except OSError as e:
        fails("seek", e)
    try:
        s.fileno()
    except OSError as e:
        fails("fileno", e)
    with s:
        pass
    try:
        s.getvalue()
    except ValueError as e:
        fails("closed", e)
    b = io.BytesIO()
    w = io.TextIOWrapper(b, encoding="latin-1", newline="\r\n", write_through=True)
    print(w, w.write("né\n"), b.getvalue(), w.line_buffering)


def count(f: TextIO) -> int:
    return sum(len(line) for line in f)


def shout(f: IO[str], text: str) -> None:
    f.write(text.upper() + "\n")


def main() -> None:
    os.makedirs("build", exist_ok=True)
    writing()
    encodings()
    line_ends()
    positions()
    memory()
    put(b"ab\ncd\n")
    with open(PATH) as f:
        print(count(f), count(io.StringIO("xyz\n")))
    shout(sys.stdout, "loud")
    print("between")
    sys.stdout.write("no newline;")
    sys.stdout.flush()   # (without it CPython writes the bytes before the text that waits)
    sys.stdout.buffer.write(b" bytes\n")
    print("flushed", flush=True)
    print(sys.stdout.name, sys.stdout.mode, sys.stdout.encoding, sys.stdout.fileno(), sys.stdout.writable(), sys.stdout.readable())
    out = sys.stdout
    print("to a name", file=out)
    put(b"x" * 8191 + b"\r\nnext\r\nlast")
    with open(PATH, newline="\r\n") as f:
        print(len(f.readline()), f.tell(), f.readline(), f.tell())
    put(b"x" * 8190 + b"\r\rabc\r\nlast")
    with open(PATH, newline="\r\n") as f:
        print(len(f.readline()), f.tell(), f.readline(), f.tell())
    os.remove(PATH)


main()
