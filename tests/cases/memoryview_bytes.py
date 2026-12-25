# mypy: disable-error-code="comparison-overlap, arg-type"
"""memoryview of a bytes and of a bytearray: items, parts, stores, what it answers, its end."""
from collections.abc import Callable


def error(what: str, f: Callable[[], object]) -> None:
    try:
        f()
        print(what, "raised nothing")
    except (TypeError, ValueError, IndexError) as e:
        print(what, type(e).__name__, e)


def total(v: memoryview) -> int:
    t = 0
    for i in range(len(v)):
        t += v[i]
    return t


def fill(v: memoryview, n: int) -> None:
    for i in range(len(v)):
        v[i] = (i * n) & 255


def reads() -> None:
    b = b"abcdef"
    v = memoryview(b)
    print(len(v), v[0], v[-1], v[5], v[-6], total(v), bool(v), bool(v[3:3]))
    for i in (6, -7, 2**70, -(2**70), 2**63 - 1, -(2**63)):
        error(f"v[{i}]", lambda: v[i])
    print(v[1:3].tobytes(), v[5:2].tobytes(), v[-3:].tobytes(), v[:-4].tobytes(), v[10:].tobytes(), v[-100:100].tobytes())
    w = v[1:5]
    print(w[1:3].tobytes(), w[-1], len(w[2:]), w[:].tolist(), list(w), list(reversed(w)))
    error("w[4]", lambda: w[4])
    print(max(v), sum(v), sorted(v)[:2], 97 in v, 5 in v, 300 in v, -1 in v)
    print(v.index(99), v.index(99, -5, -1), v.count(97), v.count(500))
    error("index", lambda: v.index(5))
    error("index 300", lambda: v.index(300))
    error("index after", lambda: v.index(99, 3))
    print(v.hex(), v.hex(":"), v.hex(":", 2), v.tobytes("A"), v.tobytes(None))
    error("tobytes", lambda: v.tobytes("X"))
    print([v[:5].hex("-", n) for n in (-3, -2, -1, 0, 2, 3, 4, 5, 9)], v[:0].hex(":"))
    error("hex", lambda: v.hex("::"))
    error("hex", lambda: v.hex("\u00e9"))
    k = slice(1, -1)
    print(v[k].tobytes(), v[slice(None, 2)].tobytes())


def answers() -> None:
    b = b"abcdef"
    a = bytearray(b)
    v, x = memoryview(b), memoryview(a)
    print(v == b, b == v, v == a, a == v, v == x, v != b, v == b"abc", v[:3] == b"abc", v == memoryview(b[:]))
    print(v == 5, v == "a", v is memoryview(v), v[:] == v)
    print(hash(v) == hash(b), hash(v[1:3]) == hash(b"bc"), {v[:2]: 1}[memoryview(b"ab")])
    error("hash", lambda: hash(x))
    error("hash readonly", lambda: hash(x.toreadonly()))
    for m in (v, x, x[1:3], x.toreadonly()):
        print(m.nbytes, m.itemsize, m.format, m.ndim, m.shape, m.strides, m.suboffsets, m.readonly, m.obj, m.contiguous, m.c_contiguous, m.f_contiguous)
    print(isinstance(v, memoryview), type(v).__name__)


def stores() -> None:
    a = bytearray(b"abcdef")
    v = memoryview(a)
    v[0] = 90
    v[-1] = 255
    print(a, v.tobytes())
    v[1:3] = b"xy"
    v[3:5] = v[0:2]
    v[0:0] = b""
    print(a)
    v[0:4] = v[2:6]
    print(a)
    v[1:5] = v[0:4]
    print(a)
    v[slice(0, 2)] = bytearray(b"--")
    print(a)
    fill(v, 7)
    print(a, total(v))
    part = v[2:4]
    part[0] += 1
    part[1] ^= 255
    print(a, part.tolist())

    def put(m: memoryview, i: int, n: int) -> object:
        m[i] = n
        return None

    def put_part(m: memoryview, i: int, j: int, n: bytes) -> object:
        m[i:j] = n
        return None

    ro = memoryview(b"abc")
    for m, i, n in ((ro, 0, 1), (ro, 99, 1), (v, 99, 1), (v, 99, 300), (v, -7, 300), (v, 0, 300), (v, 0, -1), (v, 0, 2**70), (v, 2**70, 0), (v.toreadonly(), 0, 1)):
        error(f"m[{i}] = {n}", lambda: put(m, i, n))
    for m, i, j, p in ((ro, 0, 1, b"x"), (v, 0, 2, b"x"), (v, 0, 2, b"xyz"), (v, 9, 12, b"x"), (v[1:1], 0, 1, b"")):
        error(f"m[{i}:{j}] = {p!r}", lambda: put_part(m, i, j, p))


def uses() -> None:
    v = memoryview(b"hello world")
    a = bytearray(b"[")
    a += v[:5]
    a.extend(v[5:])
    a[0:1] = v[6:8]
    print(a, bytes(v[1:3]), bytearray(v[3:5]), b"<" + v[:2], a + v[:1])
    print(b"hello".find(v[1:3]), b"hello".startswith(v[:4]), v[2:4] in b"hello", int.from_bytes(v[:4], "big"), int.from_bytes(v[:2]))
    print(bytes(v[:5]).decode())


def changed() -> None:
    a = bytearray(b"abc")

    def head() -> int:
        return memoryview(a)[0]

    print(head())
    a.append(100)  # (no view is left)
    with memoryview(a) as v:
        print(v[3], len(v))
    a.append(101)
    v = memoryview(a)
    v.release()
    a.clear()
    print(a)


def ended() -> None:
    a = bytearray(b"abc")
    v = memoryview(a)
    part = v[1:]
    same = v
    v.release()
    v.release()
    print(part.tobytes(), same is v, v == v, v == a, same == part)
    error("item", lambda: v[0])
    error("len", lambda: len(v))
    error("tobytes", lambda: v.tobytes())
    error("tolist", lambda: len(v.tolist()))
    error("hex", lambda: v.hex())
    error("hash", lambda: hash(v))
    error("nbytes", lambda: v.nbytes)
    error("format", lambda: v.format)
    error("readonly", lambda: v.readonly)
    error("obj", lambda: v.obj)
    error("shape", lambda: v.shape)
    error("part", lambda: v[0:1])
    error("readonly", lambda: v.toreadonly())
    error("again", lambda: memoryview(v))
    error("bytes", lambda: bytes(v))
    error("list", lambda: len(list(v)))
    error("index", lambda: v.index(1))
    error("count", lambda: v.count(1))
    error("bool", lambda: bool(v))

    def put() -> object:
        v[0] = 1
        return None

    def enter() -> object:
        with v:
            print("entered")
        return None

    error("store", put)
    error("with", enter)


def main() -> None:
    reads()
    answers()
    stores()
    uses()
    changed()
    ended()


if __name__ == "__main__":
    main()
