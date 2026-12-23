"""snakehead.ffi: functions without hints that take and return cdata: type inference writes
Annotated[ffi.CData, "..."] (tests/ffi_test.py compares the output with CPython's, and the program
with its hints written in with annotated.py)."""
from _tiny_pointers import ffi, lib


def make(n):
    xs = ffi.new("int32_t[]", n)
    lib.tiny_fill(xs, n, 3)
    return xs


def total(xs, n):
    # called with an array and with a pointer: a pointer takes both
    s = 0
    for i in range(n):
        s += xs[i]
    return s


def firsts(ps):
    return [p[0] for p in ps]


def pick(n):
    if n == 0:
        return ffi.NULL
    if n == 1:
        return ffi.new("int *", 1)
    return None


def describe(p):
    if p is None:
        return "none"
    return "null" if p == ffi.NULL else str(p[0])


def value(box):
    return lib.tiny_box_get(box)


def main() -> None:
    xs = make(4)
    print(len(xs), total(xs, 4), total(xs + 1, 2), firsts([xs + 1, xs + 2]))
    print([describe(pick(i)) for i in range(3)])
    boxes = []
    for i in range(3):
        boxes.append(lib.tiny_box_new(i))
    print([value(b) for b in boxes])
    for b in boxes:
        lib.tiny_box_free(b)


if __name__ == "__main__":
    main()
