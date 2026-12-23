"""Binary files: open(), the buffered classes and the raw one, and what they raise."""

import io
import os


def fails(what: str, e: BaseException) -> None:
    print(what, type(e).__name__, e)


def writing(path: str) -> None:
    with open(path, "wb") as f:
        print(f, f.mode, f.name, f.closed, f.readable(), f.writable(), f.seekable(), f.isatty())
        print(f.write(b"hello\nworld\n"), f.tell(), f.write(b""), f.write(b"x" * 10))
        f.writelines([b"one\n", b"two\n"])
        print(f.seek(2), f.write(b"LL"), f.tell(), f.seek(0, 2), f.seek(-3, 2), f.tell())
        print(f.truncate(), f.tell(), f.truncate(8), f.tell())
        try:
            f.read()
        except OSError as e:
            fails("read", e)
        try:
            f.readline()
        except OSError as e:
            fails("readline", e)
    print(f.closed)
    f.close()
    try:
        f.write(b"x")
    except ValueError as e:
        fails("write", e)
    try:
        f.flush()
    except ValueError as e:
        fails("flush", e)
    try:
        f.tell()
    except ValueError as e:
        fails("tell", e)
    try:
        with f:
            print("not here")
    except ValueError as e:
        fails("with", e)


def reading(path: str) -> None:
    with open(path, "rb") as f:
        print(f, f.mode, f.readable(), f.writable(), f.fileno() > 2)
        print(f.read(3), f.tell(), f.peek()[:2], f.tell(), f.readline(), f.readline(2), f.read1(), f.read(), f.read(5), f.readline())
        print(f.seek(0), f.readlines(), f.seek(1), f.readlines(1), f.seek(-2, 2), f.read(), f.seek(3), f.seek(1, 1), f.read(1))
        b = bytearray(4)
        print(f.seek(0), f.readinto(b), b, f.readinto1(b), b)
        try:
            f.write(b"x")
        except OSError as e:
            fails("write", e)
        try:
            f.truncate(1)
        except OSError as e:
            fails("truncate", e)
        try:
            f.seek(-1)
        except OSError as e:
            fails("seek", e)
        try:
            f.seek(0, 7)
        except ValueError as e:
            fails("whence", e)
        try:
            f.read(-5)
        except ValueError as e:
            fails("read -5", e)
        f.seek(0)
        print(next(f), next(f, b"none"), next(f, b"none"), [line for line in f])
    for what in ("read", "readline", "seek", "peek", "iterate", "fileno"):
        try:
            if what == "read":
                f.read()
            elif what == "readline":
                f.readline()
            elif what == "seek":
                f.seek(0)
            elif what == "peek":
                f.peek()
            elif what == "fileno":
                f.fileno()
            else:
                for line in f:
                    print(line)
        except ValueError as e:
            fails(what, e)


def updating(path: str) -> None:
    with open(path, "wb+") as f:
        print(f, f.mode, f.write(b"0123456789"), f.seek(2), f.read(3), f.tell(), f.write(b"ab"), f.tell(), f.read(1), f.seek(0), f.read())
    with open(path, "rb+") as f:
        print(f.mode, f.readline(), f.write(b"END"), f.seek(0), f.read(2), f.write(b"--"), f.seek(0), f.read(), f.truncate(4), f.tell())
        f.seek(0)
        print(f.read())
    with open(path, "ab+") as f:
        print(f.mode, f.tell(), f.write(b"more"), f.tell(), f.seek(0), f.read())
    with open(path, "ab") as g:
        print(g.mode, g.tell(), g.write(b"!"), g.tell())
    with open(path, "rb") as h:
        print(h.read())


def raw(path: str) -> None:
    with open(path, "wb", buffering=0) as f:
        print(f.mode, f.write(b"raw bytes"), f.tell(), f.readable(), f.closefd)
        try:
            f.read()
        except OSError as e:
            fails("raw read", e)
    print(f)
    with io.FileIO(path) as r:
        print(r.mode, r.read(3), r.readall(), r.read(4), r.seek(4), r.readline(), r.readable(), r.writable())
        try:
            r.write(b"x")
        except OSError as e:
            fails("raw write", e)
    try:
        r.read()
    except ValueError as e:
        fails("raw closed", e)
    for mode in ("", "rw", "r++", "q", "b"):
        try:
            io.FileIO(path, mode)
        except ValueError as e:
            fails(repr(mode), e)


def opening(path: str) -> None:
    try:
        open(path + ".missing", "rb")
    except FileNotFoundError as e:
        fails("missing", e)
    try:
        open(path, "xb")
    except FileExistsError as e:
        fails("exists", e)
    try:
        open("a\0b", "rb")
    except ValueError as e:
        fails("nul", e)
    try:
        open(987, "rb")
    except OSError as e:
        print("descriptor", type(e).__name__, e.filename is None)   # (its text on Windows is CPython's own: WinError 6)
    try:
        open(-1, "rb")
    except ValueError as e:
        fails("negative", e)
    try:
        open(path, "rb", -7).close()
    except ValueError as e:
        fails("buffering", e)
    with open(path, "rb", buffering=3) as f, open(f.fileno(), "rb", closefd=False) as g:
        print(f.read(1), g.read(2), f.read())
    print(g.closed, f.closed)


def memory() -> None:
    b = io.BytesIO(b"line 1\nline 2\nrest")
    print(b.read(3), b.tell(), b.readline(), b.readlines(), b.read(), b.seek(2), b.write(b"XY"), b.getvalue(), b.tell())
    print(b.seek(25), b.write(b"far"), b.getvalue(), b.truncate(5), b.tell(), b.getvalue(), b.seek(-2, 2), b.read(), b.seek(-99, 1))
    print([x for x in b], b.readable(), b.writable(), b.seekable(), b.isatty(), b.closed)
    try:
        b.seek(-1)
    except ValueError as e:
        fails("seek", e)
    try:
        b.fileno()
    except OSError as e:
        fails("fileno", e)
    with io.BytesIO() as c:
        c.writelines([b"a", b"b"])
        print(c.getvalue())
    try:
        c.getvalue()
    except ValueError as e:
        fails("closed", e)


def total(f: io.BufferedIOBase) -> int:
    n = 0
    for line in f:
        n += len(line)
    return n


def main() -> None:
    os.makedirs("build", exist_ok=True)
    path = "build/io_binary.tmp"
    writing(path)
    reading(path)
    updating(path)
    raw(path)
    opening(path)
    memory()
    with open(path, "wb") as w:
        w.write(b"x" * 400000 + b"\nrest" + b"y" * 300000)
    with open(path, "rb") as r:
        print(len(r.readline(200000)), len(r.readline(200001)), r.readline(3), len(r.readline()), r.readline())
    with open(path, "rb") as r:
        print([len(line) for line in r])
    print(total(io.BytesIO(b"a\nbc\n")))
    with open(path, "rb") as f:
        print(total(f))
    os.remove(path)
    print(issubclass(io.UnsupportedOperation, OSError), io.DEFAULT_BUFFER_SIZE, io.SEEK_END)


main()
