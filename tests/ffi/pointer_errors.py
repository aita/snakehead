"""snakehead.ffi: what cffi finds wrong with a cdata when the program runs, raised as cffi raises
it, caught and printed, then one that ends the program (tests/ffi_test.py compares the output, the
error line and its place)."""
from _tiny_pointers import ffi, lib


def indexes(i: int) -> None:
    xs = ffi.new("int[3]", [1, 2, 3])
    one = ffi.new("int *", 5)
    try:
        print(xs[i])
    except IndexError as e:
        print("array:", e)
    try:
        print(one[i])
    except IndexError as e:
        print("owner:", e)
    try:
        xs[i] = 2**40
    except IndexError as e:
        print("store:", e)
    except OverflowError as e:
        print("store:", e)


def nulls() -> None:
    p = lib.tiny_find(b"abc", b"z")
    try:
        print(p[0])
    except RuntimeError as e:
        print(e)
    try:
        print(ffi.string(p))
    except RuntimeError as e:
        print(e)
    q = ffi.cast("double *", 0)
    try:
        q[1] = 0.5
    except RuntimeError as e:
        print(e)


def ranges() -> None:
    small = ffi.new("signed char *")
    u = ffi.new("uint16_t[2]")
    for v in [127, 128, -129, 2**70]:
        try:
            small[0] = v
            print("stored", small[0])
        except OverflowError as e:
            print(e)
    for v in [65535, 65536, -1]:
        try:
            u[1] = v
            print("stored", u[1])
        except OverflowError as e:
            print(e)
    try:
        print(ffi.new("int[]", [1, 2**31]))
    except OverflowError as e:
        print(e)


def initializers(n: int) -> None:
    try:
        print(ffi.new("char[2]", b"abc"))
    except IndexError as e:
        print(e)
    try:
        print(ffi.new("int[2]", [1, 2, 3]))
    except IndexError as e:
        print(e)
    try:
        print(ffi.new("int[]", n))
    except ValueError as e:
        print(e)
    try:
        print(ffi.new("double[]", 2**62))
    except OverflowError as e:
        print(e)
    try:
        print(ffi.new("char *", b"two"))
    except TypeError as e:
        print(e)


def arguments() -> None:
    for c in [b"a", b"", b"ab"]:
        try:
            print(lib.tiny_upper(c))
        except TypeError as e:
            print(e)
    try:
        print(lib.tiny_sum(ffi.NULL, -1))
    except OverflowError as e:
        print(e)


def buffers() -> None:
    b = ffi.buffer(ffi.new("char[4]", b"abcd"))
    try:
        print(b[4])
    except IndexError as e:
        print(e)
    try:
        b[0:2] = b"xyz"
    except ValueError as e:
        print(e)
    b[4:9] = b""
    print(b[:])


def differences() -> None:
    raw = ffi.new("char[8]")
    p = ffi.cast("int *", raw)
    q = ffi.cast("int *", raw + 5)
    try:
        print(q - p)
    except ValueError as e:
        print(e)
    print(p + 1 - p)


def main() -> None:
    indexes(3)
    indexes(-1)
    indexes(1)
    indexes(0)
    nulls()
    ranges()
    initializers(-1)
    arguments()
    buffers()
    differences()
    xs = ffi.new("int[2]")
    xs[2] = 1


if __name__ == "__main__":
    main()
