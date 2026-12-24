# SPDX-License-Identifier: MIT
"""Random operations on bytes and bytearray (tests/model_test.py), with a second name for one
bytearray and changes while it is walked."""

from rng import Rng, steps

PIECES: list[bytes] = [b"a", b"b", b"ab", b"aa", b"aba", b" ", b"  ", b"\t", b"\r\n", b"\x00", b"\xff", b"\x80\x81", b"abc" * 9, b"\x0b", b"\x0c",
                       b"\x1c", b"", b"0", b"Zz", b"'", b'"', b"\\", b"\xc3\xa9", b"\xe6\xbc\xa2", b"\xf0\x9f\x98\x80", b"\xed\xa0\x80"]


def piece(r: Rng) -> bytes:
    p = PIECES[r.below(len(PIECES))]
    return p + PIECES[r.below(len(PIECES))] if r.chance(25) else p


def bound(r: Rng, n: int) -> int:
    k = r.below(16)
    if k == 0:
        return -(2**70)
    if k == 1:
        return 2**63
    return r.between(-n - 3, n + 3)


def show(b: bytes) -> str:
    if len(b) > 200:
        h = 0
        for x in b:
            h = (h * 31 + x) & 0xFFFFFFFF
        return f"{len(b)}:{b[:30]!r}..{b[-30:]!r}{h}"
    return repr(b)


def shows(xs: list[bytes]) -> str:
    return "[" + ", ".join([show(x) for x in xs[:40]]) + "]" + str(len(xs))


def on_bytes(r: Rng, regs: list[bytes]) -> str:
    i = r.below(3)
    b = regs[i]
    n = len(b)
    op = r.below(26)
    p = piece(r)
    q = piece(r)
    lo = bound(r, n)
    hi = bound(r, n)
    if op < 5:
        regs[i] = b + p
    elif op == 5:
        regs[i] = b[lo:hi]
    elif op == 6:
        return "step " + show(b[lo:hi:r.between(-3, 3)])
    elif op == 7:
        return f"at {b[lo]}"
    elif op == 8:
        regs[i] = b.replace(p, q)
    elif op == 9:
        return "replace " + show(b.replace(p, q, r.between(-1, 4)))
    elif op == 10:
        return "split " + shows(b.split(p)) + shows(b.split(p, r.between(-1, 3))) + shows(b.split()) + shows(b.split(None, r.between(-1, 3)))
    elif op == 11:
        regs[i] = p.join(b.split(q))
    elif op == 12:
        return f"find {b.find(p)} {b.find(p, lo)} {b.find(p, lo, hi)} {b.count(p)} {b.count(p, lo, hi)} {p in b} {r.below(256) in b}"
    elif op == 13:
        return f"ends {b.startswith(p)} {b.endswith(p)} {b.startswith(p, lo, hi)} {b.endswith(p, lo, hi)}"
    elif op == 14:
        return "strip " + shows([b.strip(), b.lstrip(), b.rstrip(), b.strip(p), b.lstrip(p), b.rstrip(p)])
    elif op == 15:
        return "case " + show(b.upper()) + show(b.lower())
    elif op == 16:
        return f"compare {b < p} {b == p} {b >= p} {b < regs[0]} {b == regs[1]} {hash(b)}"
    elif op == 17:
        regs[i] = b * r.between(-1, 3)
    elif op == 18:
        h = b.hex()
        assert bytes.fromhex(h) == b
        return "hex " + h[:200]
    elif op == 19:
        errors = ["ignore", "replace", "backslashreplace"][r.below(3)]
        return "decode " + ascii_of(b.decode("utf-8", errors)) + ascii_of(b.decode("ascii", errors)) + ascii_of(b.decode("latin-1"))
    elif op == 20:
        return "decode " + ascii_of(b.decode())
    elif op == 21:
        return f"index {b.index(p)}"
    elif op == 22:
        return f"list {[x for x in b][:50]}"
    else:
        regs[i] = b"".join([piece(r) for _ in range(r.below(9))])
    if len(regs[i]) > 3000:
        regs[i] = regs[i][:100]
    return f"b{op} " + show(regs[i])


def ascii_of(s: str) -> str:
    return " ".join([str(ord(ch)) for ch in s[:80]]) + ";"


def on_array(r: Rng, arrays: list[bytearray]) -> str:
    i = r.below(3)
    a = arrays[i]
    n = len(a)
    op = r.below(27)
    p = piece(r)
    lo = bound(r, n)
    hi = bound(r, n)
    k = r.between(-3, 3)
    v = r.between(-1, 256) if r.chance(5) else r.below(256)
    if op < 3:
        a += p
    elif op < 6:
        a.append(v)
    elif op == 6:
        a.extend(p)
    elif op == 7:
        a.extend([r.below(256) for _ in range(r.below(5))])
    elif op == 8:
        a.insert(r.between(-n - 2, n + 2), v)
    elif op == 9:
        a[lo:hi] = p
    elif op == 10:
        a[lo:hi:k] = p
    elif op == 11:
        a[lo:hi] = a
    elif op == 12:
        del a[lo:hi]
    elif op == 13:
        del a[lo:hi:k]
    elif op == 14:
        x = a.pop()
        return f"pop {x} " + show(bytes(a))
    elif op == 15:
        x = a.pop(r.between(-n - 1, n))
        return f"pop {x} " + show(bytes(a))
    elif op == 16:
        a.remove(v)
    elif op == 17:
        a.reverse()
    elif op == 18:
        a *= r.between(-1, 3)
    elif op == 19:
        arrays[(i + 1) % 3] = a
        arrays[(i + 1) % 3].append(v & 255)
        return "alias " + show(bytes(a))
    elif op == 20:
        arrays[i] = a + p
    elif op == 21:
        a[r.between(-n - 1, n)] += r.between(-1, 1)
    elif op == 22:
        out: list[int] = []
        for x in a:
            out.append(x)
            if len(out) > 60:
                break
            if x % 5 == 0 and len(a) > 0:
                a.pop()
            elif x % 7 == 0:
                a.append(1)
        return f"walk {out} " + show(bytes(a))
    elif op == 23:
        return f"compare {a == p} {a < p} {a == arrays[0]} {a >= arrays[1]} {a.find(p)} {a.count(p, lo, hi)} {p in a}"
    elif op == 24:
        return f"text {a[lo:hi]!r}"[:300] + f"{a[lo:hi:k]!r}"[:300]
    elif op == 25:
        arrays[i] = a.replace(p, piece(r))
    else:
        arrays[i] = bytearray(piece(r))
    if len(arrays[i]) > 3000:
        del arrays[i][50:]
    return f"a{op} " + show(bytes(arrays[i]))


def main() -> None:
    seed, order = steps()
    regs = [b"", b"abc", b"\xff\x00 x"]
    arrays = [bytearray(), bytearray(b"abc"), bytearray(b"0123456789")]
    for n in order:
        r = Rng(seed, n)
        try:
            line = on_bytes(r, regs) if r.chance(45) else on_array(r, arrays)
        except (ValueError, IndexError, UnicodeError) as e:
            line = f"{type(e).__name__}: {e}"
        print(n, line)


main()
