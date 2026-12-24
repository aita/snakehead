"""snakehead.ffi: structs, unions and arrays of them, compiled and under CPython's cffi
(tests/ffi_test.py compares the output)."""
from _tiny_structs import ffi, lib


def members() -> None:
    p = ffi.new("tiny_point *")
    print(p, p.x, p.weight, p.tag, p.on, p.big, p.shape, p.label, p.next == ffi.NULL)
    p.x = 7
    p.y = -7
    p.weight = 2.5
    p.tag = b"T"
    p.name = b"tiny"
    p.history = [1, 2, 3]
    p.small = -128
    p.on = True
    p.ratio = 0.1
    p.big = 2**64 - 1
    p.shape = lib.TINY_LINE
    print(p.x, p.y, p.weight, p.tag, ffi.string(p.name), list(p.history), p.small, p.on, p.ratio, p.big, p.shape)
    p.x += 3
    p.history[1] *= 10
    p.name[0] = b"T"
    print(p.x, p.history[1], ffi.string(p.name), len(p.name), p[0].x, p[0])
    label = ffi.new("char[]", b"kept by a local")
    p.label = label
    print(ffi.string(p.label))
    lib.tiny_point_move(p, 1, 1)
    print(p.x, p.y, list(p.history))


def linked_list() -> None:
    a = ffi.new("tiny_point *", {"x": 1})
    b = ffi.new("tiny_point *", {"x": 2, "next": a})
    c = ffi.new("tiny_point *", {"x": 3, "next": b, "name": b"head", "history": [9]})
    print(lib.tiny_point_chain(c), c.next.next.x, c.next.next.next == ffi.NULL, c.next == b, list(c.history))
    node = c
    total = 0
    while node:
        total += node.x
        node = node.next
    print(total)


def nested() -> None:
    r = ffi.new("tiny_rect *")
    lib.tiny_rect_init(r)
    print(r.lo.x, r.hi.y, r.cells[1][2], r.corners[0] == ffi.NULL, r.corners[1].x, ffi.string(r.hi.label))
    r.lo.x = 50
    lo = r.lo
    lo.y = 60
    print(r.lo.x, r.lo.y, lo == r.lo, len(r.cells), len(r.cells[0]))
    r.hi = r.lo
    print(r.hi.x, r.corners[1].y)
    r.hi = {"x": 5, "tag": b"h"}
    print(r.hi.x, r.hi.y, r.hi.tag)
    r.lo = [8, 9, 0.25]
    print(r.lo.x, r.lo.y, r.lo.weight)
    r.cells = [[1, 2, 3], [4, 5, 6]]
    r.cells[0] = [7, 8]
    print([list(row) for row in r.cells])
    r.corners[0] = ffi.addressof(r.lo)
    r.corners[0].x = 1234
    print(r.lo.x)
    s = lib.tiny_rect_shared()
    s.cells[0][0] = 77
    print(lib.tiny_rect_shared().cells[0][0])


def arrays() -> None:
    ps = ffi.new("tiny_point[]", [{"x": 1}, {"x": 2, "y": 20}, [3, 30]])
    print(ps, len(ps), [p.x for p in ps], ps[1].y, lib.helper_points(ps, len(ps)))
    ps[0] = ps[2]
    ps[1].x = 4
    print([(p.x, p.y) for p in ps], (ps + 1).x, (ps + 1)[1].y)
    for p in ps:
        p.y += 1
    print([p.y for p in list(ps)])
    q = ffi.new("tiny_point[2]")
    q[1] = ps[1]
    print(q[0].x, q[1].x, ffi.sizeof(q) == 2 * ffi.sizeof("tiny_point"))


def unions() -> None:
    w = ffi.new("union tiny_word *", {"real": 1.0})
    print(w, hex(w.whole), sorted(list(w.bytes)))
    w.whole = 0
    w.bytes = b"\x01\x01\x01\x01"
    print(w.whole, ffi.new("union tiny_word *", [5]).whole)


def by_value() -> None:
    p = lib.tiny_point_make(30, 12)
    print(p.x, p.weight, ffi.string(p.label), p)
    print(lib.tiny_point_sum(p), p.x, lib.tiny_point_sum({"x": 1, "y": 2}), lib.tiny_point_sum([5, 5]))
    h = ffi.new("tiny_point *", p)
    p.x = 0
    print(h.x, lib.tiny_point_sum(h[0]))
    c = lib.helper_mix({"r": 0, "g": 100, "b": 200}, [100, 100, 0], 0.5)
    print(c.r, c.g, c.b, lib.tiny_point_make(1, 2).y)


def partial() -> None:
    st = ffi.new("struct tiny_stat *")
    print(lib.tiny_stat_get(b"/etc/hosts", st), st.size, lib.tiny_stat_get(b"x", st), st.size)
    print(ffi.sizeof("struct tiny_stat"), ffi.offsetof("struct tiny_stat", "size"), ffi.sizeof("tiny_rgb"))


def addresses() -> None:
    r = ffi.new("tiny_rect *", {"cells": [[1, 2, 3]]})
    x = ffi.addressof(r, "hi", "x")
    x[0] = 99
    print(r.hi.x, ffi.addressof(r.hi) - ffi.addressof(r.lo), ffi.addressof(r, "cells", 1)[0][0])
    cell = ffi.addressof(r, "cells", 0, 2)
    print(cell[0], cell == r.cells[0] + 2, ffi.offsetof("tiny_rect", "hi", "y") - ffi.offsetof("tiny_rect", "hi"))
    xs = ffi.new("int[4]", [1, 2, 3, 4])
    print(ffi.addressof(xs, 2)[0], len(ffi.addressof(xs)[0]))
    ffi.memmove(xs, ffi.addressof(xs, 1), 12)
    print(list(xs))
    raw = ffi.new("char[8]")
    ffi.memmove(raw, b"abcdef", 6)
    ffi.memmove(raw + 1, raw, 3)
    print(ffi.string(raw))
    back = bytearray(4)
    ffi.memmove(back, raw, 4)
    print(back, len(ffi.buffer(r)) == ffi.sizeof("tiny_rect"))


def order(log: list[str], n: int) -> int:
    log.append(str(n))
    return n


def evaluation() -> None:
    log: list[str] = []
    ps = ffi.new("tiny_point[2]")
    ps[order(log, 1)].x = order(log, 5)
    ps[order(log, 0)] = {"y": order(log, 7), "x": order(log, 6)}
    ps[order(log, 1)].y += order(log, 8)
    print(log, [(p.x, p.y) for p in ps])


def errors() -> None:
    p = ffi.new("tiny_point *")
    try:
        p.x = 2**31
    except OverflowError as e:
        print(e)
    try:
        p.shape = -1
    except OverflowError as e:
        print(e)
    try:
        p.name = b"much too long"
    except IndexError as e:
        print(e)
    try:
        p.tag = b""
    except TypeError as e:
        print(e)
    try:
        p.history = [1, 2, 3, 4]
    except IndexError as e:
        print(e)
    try:
        print(p.history[3])
    except IndexError as e:
        print(e)
    try:
        ffi.new("tiny_point *", {"x": 1, "small": 200})
    except OverflowError as e:
        print(e)
    try:
        print(p[1].x)
    except IndexError as e:
        print(e)
    ps = ffi.new("tiny_point[2]")
    try:
        ps[2].x = 1
    except IndexError as e:
        print(e)


def garbage() -> None:
    head = ffi.new("tiny_point *")
    keep = [ffi.new("tiny_point *", {"x": i % 10}) for i in range(5)]
    for i in range(4):
        keep[i].next = keep[i + 1]
    head.next = keep[0]
    total = 0
    for i in range(2000):
        r = ffi.new("tiny_rect *", {"lo": {"x": i}, "hi": [i, 1]})
        lo = r.lo
        total += lo.x + r.hi.y + lib.tiny_point_make(i, 1).x
    print(total, lib.tiny_point_chain(head))


def shown(what: str, n: int) -> int:
    print(what, end=" ")
    return n


def in_place() -> None:
    """A member of an item, p[i].name, read and written where it is."""
    ps = ffi.new("tiny_point[]", 3)
    for i in range(3):
        ps[i].x = i * 10
        ps[i].weight = i / 2
        ps[i].x += 1
        ps[i].y -= i
    print([p.x for p in ps], [p.y for p in ps], ps[2].weight, ps[2].next == ffi.NULL)
    ps[1].next = ps + 2
    ps[1].name = b"one"
    ps[1].history = [4, 5]
    ps[1].history[2] = 6
    ps[1].tag = b"t"
    ps[1].on = True
    print(ps[1].next[0].x, ps[1].next.weight, ffi.string(ps[1].name), list(ps[1].history), ps[1].tag, ps[1].on)
    ps[shown("index", 0)].x = shown("value", 9)
    ps[shown("index", 0)].x += shown("value", 1)
    print(ps[0].x)
    q = ps + 1
    q[-1].y = 77
    print(ps[0].y, q[-1].y, q[1].x)
    rs = ffi.new("tiny_rect[]", 2)
    rs[1].lo.x = 3
    rs[1].cells[1][2] = 4
    rs[1].hi = rs[1].lo
    print(rs[1].lo.x, rs[1].hi.x, rs[1].cells[1][2], rs[0].hi.x)
    one = ffi.new("tiny_point *")
    one[0].x = 5
    print(one.x)
    for k in (3, -1):
        try:
            ps[k].x = 1
        except IndexError as e:
            print(e)
        try:
            print(ps[k].weight)
        except IndexError as e:
            print(e)
    try:
        one[1].x = 1
    except IndexError as e:
        print(e)
    try:
        ps[0].x = 2**40
    except OverflowError as e:
        print(e)


def first_of_new() -> int:
    """The struct keeps the memory it is in, whose own cdata is gone."""
    o = ffi.new("tiny_point[]", [{"x": 8}, {"x": 9}])[1]
    keep = [ffi.new("tiny_point[]", 50) for _ in range(20)]
    o.y = len(keep)
    x: int = o.x
    y: int = o.y
    return x * 100 + y


def bound() -> None:
    """A struct of an array bound to a name: read and written where it is."""
    ps = ffi.new("tiny_point[]", 4)
    for i in range(4):
        o = ps[i]
        o.x = i
        o.y += i * 2
        o.weight = o.x / 2
        o.name = [b"n0", b"n1", b"n2", b"n3"][i]
        o.history[1] = 5 + i
    for o in ps:
        o.x += 100
    print([p.x for p in ps], [p.y for p in ps], [p.weight for p in ps], ffi.string(ps[2].name), list(ps[3].history))
    a, b = ps[0], ps[1]
    a.next = ps + 2
    b.x, a.x = a.x, b.x
    print(a.x, b.x, a.next.x, a == ps[0])
    q = ps[0]
    q = ps[1] if q.x > 100 else ps[2]
    q.x = -1
    print([p.x for p in ps])
    r = ffi.new("tiny_rect *")
    lo = r.lo
    hi = r.hi
    lo.x = 4
    hi.x = lo.x + 1
    rs = ffi.new("tiny_rect[]", 2)
    for one in rs:
        inner = one.hi
        inner.y = 6
    print(r.lo.x, r.hi.x, rs[1].hi.y, first_of_new())
    late = ps[3]
    ps = ffi.new("tiny_point[]", 1)
    late.y = 55
    print(late.x, late.y, len(ps))
    try:
        o = ps[1]
        o.x = 1
    except IndexError as e:
        print(e)
    try:
        late.x = 2**40
    except OverflowError as e:
        print(e)


def main() -> None:
    members()
    linked_list()
    nested()
    arrays()
    unions()
    by_value()
    partial()
    addresses()
    evaluation()
    errors()
    garbage()
    in_place()
    bound()


if __name__ == "__main__":
    main()
