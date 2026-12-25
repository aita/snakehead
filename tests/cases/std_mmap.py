# mypy: disable-error-code="arg-type, func-returns-value"
"""mmap: a file's bytes as memory, by its own methods and through a memoryview."""
import mmap
import os
import struct
import tempfile
from collections.abc import Callable


def error(what: str, f: Callable[[], object]) -> None:
    try:
        f()
        print(what, "raised nothing")
    except (TypeError, ValueError, IndexError, OverflowError, OSError, BufferError) as e:
        print(what, type(e).__name__, e)


def put(m: mmap.mmap, i: int, x: int) -> int:
    m[i] = x
    return 0


def put_part(m: mmap.mmap, a: int, b: int, x: bytes) -> int:
    m[a:b] = x
    return 0


def put_view(v: memoryview, i: int, x: int) -> int:
    v[i] = x
    return 0


def nothing(f: Callable[[], None]) -> int:
    f()
    return 0


def reads(m: mmap.mmap) -> None:
    print(len(m), m[0], m[-1], m[1:4], m[5:2], m[:], m)
    for i in (15, -16, 2**70):
        error("item", lambda: m[i])
    print(m.find(b"o"), m.find(b"o", 5), m.find(b"o", -3), m.find(b"zz"), m.find(b"o\nw"), m.find(b"c", 0, 14), m.find(b""))
    print(m.rfind(b"o"), m.rfind(b"o", 0, 5), m.rfind(b"zz"), m.find(b"abc", -3))
    for far in (2**63, -(2**63) - 1):
        error("find", lambda: m.find(b"a", far))
        error("rfind", lambda: m.rfind(b"a", 0, far))
    print(m.tell(), m.read(3), m.readline(), m.readline(), m.read(), m.read(), m.readline(), m.tell())
    print(m.seek(0), m.read_byte(), m.tell(), m.seek(-1, 2), m.read_byte(), m.seek(3), m.seek(2, 1), m.read(4), m.find(b"o"))
    error("read byte", lambda: (m.seek(0, 2), m.read_byte())[1])
    for at, whence in ((99, 0), (-1, 0), (0, 5), (1, 2)):
        error("seek", lambda: m.seek(at, whence))
    print(m.size(), m.closed, list(m)[:3])


def writes(m: mmap.mmap) -> None:
    m.seek(2)
    print(m.write(b"XY"), m[:6])
    m.write_byte(65)
    error("write byte", lambda: nothing(lambda: m.write_byte(300)))
    m.seek(14)
    error("write", lambda: m.write(b"abc"))
    m[0] = 72
    m[0:2] = b"hh"
    error("store", lambda: put(m, 0, 300))
    error("store", lambda: put(m, 99, 1))
    error("store part", lambda: put_part(m, 0, 2, b"h"))
    m.move(0, 6, 5)
    print(m[:])
    error("move", lambda: nothing(lambda: m.move(0, 6, 50)))
    m.flush()
    m.flush(0, 4)
    m.madvise(mmap.MADV_WILLNEED)


def made(fd: int) -> None:
    error("longer", lambda: mmap.mmap(fd, 100))
    error("negative", lambda: mmap.mmap(fd, -1))
    error("offset", lambda: mmap.mmap(fd, 0, offset=mmap.ALLOCATIONGRANULARITY))
    error("odd offset", lambda: mmap.mmap(fd, 3, offset=1))
    error("empty", lambda: mmap.mmap(-1, 0))
    error("access", lambda: mmap.mmap(fd, 5, access=9))
    error("access and flags", lambda: mmap.mmap(fd, 5, access=mmap.ACCESS_READ, flags=mmap.MAP_PRIVATE))
    with mmap.mmap(-1, 10) as m:
        error("size", lambda: m.size())
        print(m[:], mmap.PAGESIZE > 0)
    print(m.closed, m)


def accesses(fd: int, m: mmap.mmap) -> None:
    r = mmap.mmap(fd, 0, access=mmap.ACCESS_READ)
    c = mmap.mmap(fd, 0, access=mmap.ACCESS_COPY)
    p = mmap.mmap(fd, 0, flags=mmap.MAP_PRIVATE, prot=mmap.PROT_READ)
    error("store", lambda: put(r, 0, 1))
    error("store", lambda: put_part(r, 0, 1, b"a"))
    error("store", lambda: put(p, 0, 1))
    error("write", lambda: r.write(b"a"))
    error("move", lambda: nothing(lambda: r.move(0, 1, 1)))
    r.flush()
    m[0] = 90
    c[0] = 1
    print(r[0], m[0], c[0], p[0], r)
    for x in (r, c, p):
        x.close()


def views(fd: int, m: mmap.mmap) -> None:
    r = mmap.mmap(fd, 0, access=mmap.ACCESS_READ)
    v = memoryview(r)
    w = memoryview(m)
    print(v.readonly, w.readonly, len(v), v[0], v[-1], w.nbytes, hash(v) == hash(r[:]))
    error("item", lambda: v[15])
    error("store", lambda: put_view(v, 0, 1))
    w[0] = 97
    w[1:3] = b"--"
    parts = memoryview(mmap.mmap(fd, 0))   # (never closed: parts of it are let go of below)
    parts[4:12].cast("I")[1] = 0x41424344
    struct.pack_into("<H", w, 13, 0x4142)
    print(m[:], r[:], w == m[:], v.tolist() == list(m[:]), struct.unpack_from("<IB", w, 7), parts.cast("b")[2], parts[:4].cast("I")[0], v.index(97))
    error("close", lambda: nothing(m.close))
    print(m.closed)
    part = w[2:4]
    w.release()
    error("close with a part", lambda: nothing(m.close))
    part.release()
    m.close()
    m.close()
    print(m.closed, m)
    error("read", lambda: m[0])
    error("len", lambda: len(m))
    error("read", lambda: m.read())
    error("find", lambda: m.find(b"a"))
    error("view", lambda: memoryview(m))
    error("size", lambda: m.size())
    error("flush", lambda: nothing(lambda: m.flush()))
    error("close", lambda: nothing(r.close))
    with v:
        print(v.tolist()[:2])
    r.close()
    print(r.closed)


def total(m: mmap.mmap) -> int:
    v = memoryview(m)
    t = sum(v) + sum(v[2:5])
    return t


def main() -> None:
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "x")
        with open(path, "wb") as out:
            out.write(b"hello\nworld\nabc")
        with open(path, "r+b") as f:
            fd = f.fileno()
            m = mmap.mmap(fd, 0)
            reads(m)
            writes(m)
            made(fd)
            accesses(fd, m)
            print(total(m))
            views(fd, m)
        with open(path, "rb") as g:
            print(g.read())
            m = mmap.mmap(g.fileno(), 0, access=mmap.ACCESS_READ)
        with memoryview(m) as v:
            print(sum(v))
        m.close()
        print(m.closed)


main()
