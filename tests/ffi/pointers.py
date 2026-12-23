"""snakehead.ffi: char and char * as bytes, pointers and ffi.new, ffi.NULL, ffi.string, ffi.cast
and ffi.buffer, compiled and under CPython's cffi (tests/ffi_test.py compares the output)."""
from _tiny_pointers import ffi, lib


def displays() -> None:
    """The program's first cdata, used where they are made."""
    print([x for x in ffi.new("short[2]", [4, 5])], len(ffi.new("long[3]")))
    for x in ffi.new("int[2]", [1, 2]):
        print(x)


def chars() -> None:
    print(lib.tiny_upper(b"q"), lib.tiny_upper(b"!"))
    print(lib.strlen(b""), lib.strlen(b"four"), lib.strlen(b"nul\x00after"))
    greeting = lib.tiny_greeting()
    print(ffi.string(greeting), ffi.string(greeting, 5), greeting[0], greeting[6])
    print(ffi.string(greeting + 6), ffi.string(greeting).decode())
    name = ffi.new("char[]", b"stressed")
    print(len(name), ffi.sizeof(name), name)
    print(lib.tiny_reverse(name), ffi.string(name), name[8])
    name[0] = b"D"
    name[3] = b"\x00"
    print(ffi.string(name), list(name))
    room = ffi.new("char[16]", b"abc")
    print(ffi.string(room), len(room), room)
    exact = ffi.new("char[3]", b"xyz")
    print(ffi.string(exact), ffi.string(exact, 2), ffi.string(exact, 10))
    one = ffi.new("char *", b"z")
    print(one[0], one, ffi.string(one))


def find(text: bytes, c: bytes) -> bytes:
    p = lib.tiny_find(text, c)
    if p == ffi.NULL:
        return b"(none)"
    return ffi.string(p)


SETTING = b"module=constant"


def kept_bytes() -> None:
    """Pointers into bytes the program keeps: a literal, a constant, a local."""
    p = lib.tiny_find(b"literal=kept\xff\x00 9", b"=")
    q = lib.tiny_find(SETTING, b"=")
    text = b"local" + b"=value"
    r = lib.tiny_find(text, b"=")
    junk = [bytes(i % 7 + 20) for i in range(200)]
    print(len(junk), ffi.string(p), ffi.string(q), ffi.string(r))


def nulls() -> None:
    print(find(b"key=value", b"="), find(b"key=value", b"?"))
    p = lib.tiny_find(b"abc", b"x")
    print(p, ffi.NULL, p == ffi.NULL, ffi.NULL == p, p != ffi.NULL)
    if p:
        print("found")
    if not p:
        print("not found")
    print(bool(p), bool(ffi.new("int *")), bool(ffi.NULL))
    print(lib.tiny_same(ffi.NULL) == ffi.NULL)


def ints() -> None:
    p = ffi.new("int *", 7)
    print(p, p[0])
    p[0] += 5
    p[0] = p[0] * 2
    print(p[0])
    xs = ffi.new("int32_t[]", [3, 1, 4, 1, 5])
    print(xs, len(xs), list(xs), lib.tiny_sum(xs, len(xs)))
    print(lib.tiny_sum(xs + 2, 3), lib.tiny_sum(ffi.NULL, 0))
    lib.tiny_fill(xs, 4, 100)
    print([x + 1 for x in list(xs)])
    total = 0
    for x in xs:
        xs[4] = 1000
        total += x
    print(total)
    grid = ffi.new("int[2][3]")
    for i in range(2):
        for j in range(3):
            grid[i][j] = 10 * i + j
    print(len(grid), len(grid[1]), list(grid[1]), ffi.sizeof(grid))
    q = xs + 3
    print(q - xs, q[0], q[-1], q > xs, q <= xs, q - 3 == xs, 1 + xs == xs + 1)
    n = 3
    made = ffi.new("long long[]", n)
    made[n - 1] = 2**62
    print(list(made), made)
    empty = ffi.new("int[]", 0)
    print(len(empty), list(empty), empty)


def numbers() -> None:
    table = lib.tiny_table()
    print(table[0], table[3])
    table[1] = 9.25
    print(lib.tiny_table()[1])
    f = ffi.new("float *", 0.1)
    d = ffi.new("double[3]", [0.5, 0.25])
    print(f[0], list(d))
    b = ffi.new("bool[2]", [True])
    b[1] = b[0]
    print(b[0], b[1], list(b))
    u = ffi.new("uint64_t *", 2**64 - 1)
    print(u[0])
    small = ffi.new("signed char[2]", [-128, 127])
    print(small[0], small[1])


def pointers_to_pointers() -> None:
    parts = ffi.new("const char *[4]")
    n = lib.tiny_split(b"a,bc,def", b",", parts, 4)
    print(n, parts, parts[3], parts[n] == ffi.NULL)
    words = ffi.new("char[]", b"x-yy-zzz")
    n = lib.tiny_split(words, b"-", parts, 4)
    print([ffi.string(parts[i]) for i in range(n)])
    slot = ffi.new("void **")
    print(lib.helper_peek(slot), slot[0])
    keep = ffi.new("int *", 3)
    slot[0] = keep
    print(lib.helper_peek(slot), ffi.cast("int *", slot[0])[0], slot[0] == keep)
    held = [ffi.new("char[]", b"one"), ffi.new("char[]", b"two")]
    names = ffi.new("char *[]", held)
    print(len(names), ffi.string(names[1]))


def casts() -> None:
    c = ffi.cast("int", 2**32 + 5)
    print(c, int(c), int(ffi.cast("unsigned char", -1)), int(ffi.cast("char", 65)), ffi.cast("char", 65))
    print(float(ffi.cast("float", 0.1)), int(ffi.cast("int", 3.9)), ffi.cast("double", 2))
    print(int(ffi.cast("uint64_t", -1)), int(ffi.cast("bool", 7)), ffi.cast("bool", 0))
    print(ffi.cast("void *", 0), int(ffi.cast("uintptr_t", ffi.cast("void *", 4096))))
    p = ffi.new("uint32_t *", 0x01020304)
    raw = ffi.cast("unsigned char *", p)
    print(sorted([raw[i] for i in range(4)]))
    print(ffi.sizeof("int"), ffi.sizeof("char *"), ffi.sizeof("double[5]"), ffi.sizeof(raw))


def buffers() -> None:
    data = ffi.new("unsigned char[]", b"\x01\x02\x03")
    print(lib.tiny_checksum(data, 3) == lib.tiny_checksum(b"\x01\x02\x03", 3), data[3], len(data))
    buf = ffi.buffer(data, 3)
    print(len(buf), buf[:], buf[0], buf[-1], buf[1:3], bytes(buf))
    buf[0] = b"\xff"
    buf[1:3] = b"ab"
    print(list(data))
    whole = ffi.buffer(ffi.new("int16_t[2]", [257, 514]))
    print(len(whole), whole[:])
    greeting = lib.tiny_greeting()
    print(ffi.buffer(greeting, 5)[:], len(ffi.buffer(greeting)))


def containers() -> None:
    p = ffi.new("int[]", [5, 6, 7])
    print((p + 1) in [p + 0, p + 1], [p + 0] == [p + 0], [p + 0] == [p + 1], (p + 0) not in [p + 1])
    names = {p + 0: "a", p + 1: "b"}
    print(names[p + 1], (p + 2) in names, len({p + 0, p + 0, p + 1}))
    print([p + 0, p + 1].index(p + 1), hash(p + 1) == hash(p + 1))
    texts = {"a": ffi.new("char[]", b"va"), "b": ffi.new("char[]", b"vb")}
    for k, v in texts.items():
        print(k, ffi.string(v))
    a, b = p + 1, p + 2
    q = a if len(p) > 5 else b
    print(a[0], b[0], (a, 1)[0][0], q[0], [x[0] for x in [a, b]])


class Box:
    """A C object held in a field, freed by hand."""

    def __init__(self, value: int) -> None:
        self.box = lib.tiny_box_new(value)

    def get(self) -> int:
        return lib.tiny_box_get(self.box)

    def close(self) -> None:
        lib.tiny_box_free(self.box)
        self.box = ffi.cast("tiny_box *", ffi.NULL)


def objects() -> None:
    boxes = [Box(i * i) for i in range(5)]
    print([b.get() for b in boxes])
    for b in boxes:
        b.close()
    print(boxes[0].box, boxes[0].box == ffi.NULL)


def garbage() -> None:
    """Many blocks, most dropped at once; what C memory alone points to is kept by a local."""
    slots = ffi.new("char *[8]")
    kept = [ffi.new("char[]", b"kept " + str(i).encode()) for i in range(8)]
    for i in range(8):
        slots[i] = kept[i]
    total = 0
    for i in range(3000):
        p = ffi.new("int[]", [i, i + 1, i + 2])
        total += p[2]
    print(total, [ffi.string(slots[i]) for i in range(8)])


def main() -> None:
    displays()
    chars()
    kept_bytes()
    nulls()
    ints()
    numbers()
    pointers_to_pointers()
    casts()
    buffers()
    containers()
    objects()
    garbage()


if __name__ == "__main__":
    main()
