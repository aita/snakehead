"""mmap on Unix: flags and prot, madvise(), a map longer than its file, and a map let go of without a close()."""
import mmap
import os
import tempfile
from collections.abc import Callable


def error(what: str, f: Callable[[], object]) -> None:
    try:
        f()
        print(what, "raised nothing")
    except (TypeError, ValueError, OverflowError, OSError) as e:
        print(what, type(e).__name__, e)


def put(m: mmap.mmap, i: int, x: int) -> int:
    m[i] = x
    return 0


def made(fd: int) -> None:
    error("longer", lambda: mmap.mmap(fd, 100))
    error("offset", lambda: mmap.mmap(fd, 0, offset=mmap.ALLOCATIONGRANULARITY))
    error("odd offset", lambda: mmap.mmap(fd, 3, offset=1))
    error("empty", lambda: mmap.mmap(-1, 0))
    error("access and flags", lambda: mmap.mmap(fd, 5, access=mmap.ACCESS_READ, flags=mmap.MAP_PRIVATE))
    with mmap.mmap(-1, 10) as m:
        error("size", lambda: m.size())


def dropped(fd: int) -> None:
    parts = memoryview(mmap.mmap(fd, 0))   # (never closed: parts of it are let go of)
    parts[4:12].cast("I")[1] = 0x41424344
    print(parts.cast("b")[2], parts[:4].cast("I")[0])


def main() -> None:
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "x")
        with open(path, "wb") as out:
            out.write(b"hello\nworld\nabc")
        with open(path, "r+b") as f:
            fd = f.fileno()
            made(fd)
            m = mmap.mmap(fd, 0)
            m.madvise(mmap.MADV_WILLNEED)
            p = mmap.mmap(fd, 0, flags=mmap.MAP_PRIVATE, prot=mmap.PROT_READ)
            error("store", lambda: put(p, 0, 1))
            p.close()
            dropped(fd)
            m[0] = 90
            print(m[0])
            m.close()


main()
