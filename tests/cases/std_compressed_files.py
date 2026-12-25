# The files of gzip, bz2, lzma and compression.zstd against CPython: by name and over a file object, the modes, text,
# lines, seek and tell, several streams, what trails, cut and damaged files, and the errors.
import bz2
import gzip
import io
import lzma
import os
import pathlib
import tempfile
from collections.abc import Callable
from compression import zstd

TEXT = b"".join([f"line {i}: {'x' * (i % 90)}\n".encode() for i in range(6000)])


def shown(work: Callable[[], str]) -> str:
    try:
        return work()
    except (OSError, ValueError, EOFError, lzma.LZMAError, zstd.ZstdError) as e:
        name = type(e).__name__
        return f"{name}: {e}"


def reading(name: str, f: io.BufferedIOBase) -> None:
    """The same calls for the file of each module."""
    print(name, f.readable(), f.writable(), f.seekable(), f.closed, f.tell())
    print(f.read(10), f.read(0), f.tell(), f.readline(), f.readline(4), f.tell(), len(f.read1(7)), f.tell())
    print(f.seek(5), f.read(6), f.seek(100000), f.readline(), f.seek(-20, 1), f.read(20), f.tell())
    print(f.seek(-7, 2), f.read(), f.read(), f.read1(), f.readline(), f.tell(), f.seek(10**9), f.seek(-10**9), f.tell())
    buffer = bytearray(8)
    print(f.readinto(buffer), buffer, len(f.readlines(500)), f.tell())
    f.seek(0)
    n = 0
    size = 0
    for line in f:
        n += 1
        size += len(line)
    print(n, size)
    f.seek(3)
    print(f.read() == TEXT[3:], f.read(5))
    f.seek(299990)
    print(f.read(20) == TEXT[299990:300010])
    print(shown(lambda: str(f.write(b"x"))) != "", shown(lambda: str(f.seek(0, 5))), shown(lambda: str(f.read(-2))))
    f.close()
    f.close()
    print(f.closed, shown(lambda: str(f.read(1))), shown(lambda: str(f.tell())))


def cut(name: str, whole: bytes, again: Callable[[bytes], bytes]) -> None:
    print(name, shown(lambda: str(len(again(whole)))), shown(lambda: str(len(again(whole + whole)))), shown(lambda: str(again(b""))))
    for part in (whole[: len(whole) // 2], whole[:-1], whole[:3], whole[:1]):
        print("  cut:", shown(lambda: str(again(part))))
    print("  no such file:", shown(lambda: str(again(b"no such file at all, and longer"))).split(":")[0])


def main() -> None:
    reading("gzip", gzip.GzipFile(fileobj=io.BytesIO(gzip.compress(TEXT, mtime=0))))
    reading("bz2", bz2.BZ2File(io.BytesIO(bz2.compress(TEXT))))
    reading("lzma", lzma.LZMAFile(io.BytesIO(lzma.compress(TEXT, preset=0))))
    reading("zstd", zstd.ZstdFile(io.BytesIO(zstd.compress(TEXT))))

    small = b"some words, " * 9
    cut("gzip", gzip.compress(small, mtime=0), lambda data: gzip.open(io.BytesIO(data)).read())
    cut("bz2", bz2.compress(small), lambda data: bz2.open(io.BytesIO(data)).read())
    cut("lzma", lzma.compress(small), lambda data: lzma.open(io.BytesIO(data)).read())
    cut("zstd", zstd.compress(small), lambda data: zstd.open(io.BytesIO(data)).read())
    # what trails the last stream
    print(bz2.open(io.BytesIO(bz2.compress(small) + b"and more")).read() == small, lzma.open(io.BytesIO(lzma.compress(small) + b"and more")).read() == small)
    print(shown(lambda: str(zstd.open(io.BytesIO(zstd.compress(small) + b"and more")).read())))
    packed = gzip.compress(small, mtime=0)
    print(gzip.open(io.BytesIO(packed + b"\0" * 30 + packed + b"\0")).read() == small * 2, shown(lambda: str(gzip.open(io.BytesIO(packed + b"and more")).read())))
    for at in (-8, -4, 2):
        wrong = bytearray(packed)
        wrong[at] ^= 1
        print(shown(lambda: str(gzip.open(io.BytesIO(bytes(wrong))).read())))

    # what gzip writes: the header with the file's name, and the same stream as CPython's
    out = io.BytesIO()
    with gzip.GzipFile("dir/été.txt.gz", "wb", 9, out, 1234567890) as g:
        print(g.write(b"hello "), g.write(b"world"), g.tell(), g.name, g.mode, g.writable(), g.readable())
        g.seek(20)   # (what it gives, CPython counts before what waits is packed)
        g.seek(5, 1)
        print(g.tell(), shown(lambda: str(g.seek(3))), shown(lambda: str(g.seek(0, 2))), shown(lambda: str(g.read())))
    print(out.closed, out.getvalue()[:24], len(out.getvalue()))
    back = gzip.GzipFile(fileobj=io.BytesIO(out.getvalue()))
    print(back.mtime, back.read(), back.mtime, back.peek(1), shown(lambda: str(back.write(b"x"))))
    back.rewind()
    print(back.read(5), shown(lambda: repr(gzip.GzipFile("x", "rt"))), shown(lambda: repr(gzip.GzipFile("x", "zb"))))
    odd = io.BytesIO()
    with gzip.GzipFile("名.gz", "wb", 1, odd, 0) as g:
        g.write(b"a")
        g.flush()
        print(odd.getvalue()[:10], len(odd.getvalue()) > 10)

    with tempfile.TemporaryDirectory() as folder:
        path = pathlib.Path(folder) / "words"
        lines = ["one\n", "zwei\n", "trois ü\n"]
        with gzip.open(path, "wt", encoding="utf-8", newline="\r\n") as t:
            t.writelines(lines)
        with gzip.open(path, "at", 1) as t:
            t.write("four")
        with gzip.open(path, "rt", encoding="utf-8") as t:
            print([line for line in t], t.encoding)
        with gzip.open(path) as gz:
            print(gz.read(), os.path.basename(gz.name), gz.mode)
        with bz2.open(path, "wt") as t:
            t.writelines(lines)
        with bz2.open(path, "ab", 3) as b:
            print(b.write(b"x\n"), b.tell(), b.mode, os.path.basename(b.name), b.fileno() > 0)
        with bz2.open(path, "rt") as t:
            print(t.read())
        with lzma.open(path, "wt", preset=1) as t:
            t.writelines(lines)
        with lzma.open(path, "a", format=lzma.FORMAT_ALONE) as x:
            x.write(b"y\n")
        with lzma.open(path, "rt") as t:
            print(t.readline(), t.read())
        raw = [{"id": lzma.FILTER_DELTA, "dist": 2}, {"id": lzma.FILTER_LZMA2, "preset": 2}]
        print(len(raw))
        with zstd.open(path, "wt", level=5) as t:
            t.writelines(lines)
        with zstd.ZstdFile(path, "a", options={zstd.CompressionParameter.checksum_flag: 1}) as z:
            a = z.write(b"z\n")
            z.flush()
            z.flush(2)
            print(a, z.write(b"zz\n"), z.tell(), z.mode)
        with zstd.open(path, "rt") as t:
            print(t.readlines())
        size = os.path.getsize(path)
        for turn in range(9):
            try:
                if turn == 0:
                    bz2.BZ2File(path, "x")
                elif turn == 1:
                    bz2.open(os.path.join(folder, "none"))
                elif turn == 2:
                    bz2.open(path, "rt", newline="x")
                elif turn == 3:
                    bz2.BZ2File(path, "w", compresslevel=0)
                elif turn == 4:
                    lzma.LZMAFile(path, "r", preset=3)
                elif turn == 5:
                    lzma.LZMAFile(path, "w", format=lzma.FORMAT_RAW)
                elif turn == 6:
                    lzma.LZMAFile(path, "x")
                elif turn == 7:
                    zstd.ZstdFile(path, "x")
                else:
                    zstd.ZstdFile(path, "w", level=300)
                print("no error")
            except (OSError, ValueError, TypeError) as e:
                print(turn, type(e).__name__, str(e).split(": ")[0])
        print(os.path.getsize(path) == size, os.listdir(folder))
        # a file opened for text that is refused is closed at once: the next one has its descriptor
        with open(path, "rb") as plain:
            descriptor = plain.fileno()
        for turn in range(8):
            newline, encoding = ("x", "utf-8") if turn < 4 else ("", "no-such-encoding")
            try:
                if turn % 4 == 0:
                    gzip.open(path, "rt", encoding=encoding, newline=newline)
                elif turn % 4 == 1:
                    bz2.open(path, "rt", encoding=encoding, newline=newline)
                elif turn % 4 == 2:
                    lzma.open(path, "rt", encoding=encoding, newline=newline)
                else:
                    zstd.open(path, "rt", encoding=encoding, newline=newline)
                print("no error")
            except (ValueError, LookupError) as e:
                print(turn, type(e).__name__)
            # (after the clause: CPython's exception holds the file until then)
            with open(path, "rb") as plain:
                print(plain.fileno() == descriptor)
        with bz2.BZ2File(path, "w") as closed:
            closed.write(b"x")
        with zstd.ZstdFile(path, "w") as closed_zstd:
            closed_zstd.write(b"x")
        print(closed.mode, closed_zstd.mode)


main()
