"""An int past 64 bits as a key, an index, a count or a float: CPython's exceptions, raised before
anything after them runs."""

n = 10**5000
d: dict[int, int] = {1: 2}
t: dict[tuple[int, int], int] = {}
s = {1}
xs = [1]


def a() -> None:
    print(d[n])


def b() -> None:
    print(t[(n, 1)])


def c() -> None:
    s.remove(n)


def e() -> None:
    print(d.pop(n))


def f() -> None:
    del d[n]


def g() -> None:
    xs.remove(n)


def h() -> None:
    print(xs.index(n))


def i() -> None:
    print(xs[n])


def j() -> None:
    print(chr(n))


def k() -> None:
    print("a" * n)


def l() -> None:
    print(float(n))


def m() -> None:
    raise KeyError(n)


def o() -> None:
    assert n < 0, "n"


def p() -> None:
    print(-n < 0)


def q() -> None:
    print(xs[0:n], "abc"[n:], "abc"[:n])


def r() -> None:
    print("abc"[n])


def u() -> None:
    print(n / 3)


def v() -> None:
    print(1 << n)


def w() -> None:
    print(bytes([n]))


def x() -> None:
    xs.insert(n, 4)
    print(xs)


def y() -> None:
    print(xs.pop(n))


def z() -> None:
    print(round(1.5, n))


def aa() -> None:
    print("abc".ljust(n))


def ab() -> None:
    print(f"{n:e}")


def ac() -> None:
    print(format(10**400, ".2f"))


def ad() -> None:
    print(f"{10**400:%}")


def ae() -> None:
    print(f"{10**400:g}")


def af() -> None:
    print(xs * n)


def ag() -> None:
    print(1)


def ah() -> None:
    print("%d" % n)


def ai() -> None:
    print("abc".find("a", n), "abc".find("a", -n))


def aj() -> None:
    print(f"{n:x}"[:4], f"{n:b}"[:4], f"{n:o}"[:4], hex(n)[:5])


def ba() -> None:
    del xs[n]


def bb() -> None:
    xs[n] = 3


def bc() -> None:
    print(b"ab"[n])


def bd() -> None:
    print(b"ab"[n:], b"ab" * -n, xs * -n, "a" * -n)


def be() -> None:
    print(b"ab" * n)


def bf() -> None:
    print(bytearray(b"x").pop(n))


def bg() -> None:
    print(-n / 7, 1)


def bh() -> None:
    print(n * 1.5)


def bi() -> None:
    print(1, float(n))


def bj() -> None:
    print("x", [float(n)])


def bk() -> None:
    print(n < 1.5, n / n, 5 / n, n / (n + 1))


def bl() -> None:
    print(round(1.5, -n))


def bm() -> None:
    del xs[9]


def bn() -> None:
    del xs[0]
    print(xs)
    xs.append(1)


for fn in [
    bm,
    bn,
    ba,
    bb,
    bc,
    bd,
    be,
    bf,
    bg,
    bh,
    bi,
    bj,
    bk,
    bl,
    a,
    b,
    c,
    e,
    f,
    g,
    h,
    i,
    j,
    k,
    l,
    m,
    o,
    p,
    q,
    r,
    u,
    v,
    w,
    x,
    y,
    z,
    aa,
    ab,
    ac,
    ad,
    ae,
    af,
    ag,
    ah,
    ai,
    aj,
]:
    try:
        fn()
    except (
        KeyError,
        ValueError,
        IndexError,
        OverflowError,
        AssertionError,
        MemoryError,
        TypeError,
    ) as ex:
        try:
            print(type(ex).__name__, str(ex)[:70])
        except ValueError as e2:
            print(type(ex).__name__, "text:", str(e2)[:30])
