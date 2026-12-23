"""snakehead.ffi: two generated modules in one program, and the edges of numbers, names and
assignments, compiled and under CPython's cffi (tests/ffi_test.py compares the output)."""
from collections.abc import Callable
from typing import Annotated, Any

from _tiny_callbacks import ffi as ffi2, lib as lib2
from _tiny_edges import ffi, lib

seen: list[str] = []
where = 0


@ffi2.def_extern()
def on_visit(value: int, data: Any) -> int:
    seen.append(f"visit {value}")
    return value


def show(f: Callable[[], str]) -> None:
    try:
        print(f())
    except (ValueError, OverflowError) as e:
        print(type(e).__name__, e)


def other_module_calls_back() -> None:
    # a function of a module without callbacks runs the program's code
    print(lib.edge_each(3, ffi.cast("int (*)(int, void *)", lib2.on_visit), ffi.NULL), seen)


def written_literal() -> None:
    print(ffi.string(lib.edge_shout(b"hello")))
    made = bytes([104, 105])
    print(ffi.string(lib.edge_shout(made)))


def bump() -> int:
    global where
    where += 1
    return 10


def other_array() -> int:
    global numbers
    numbers = ffi.new("int[]", [100, 200])
    return 1


numbers: Annotated[ffi.CData, "int[]"] = ffi.new("int[]", [1, 2, 3])


def other_pair() -> int:
    global pair
    pair = ffi.new("edge *", [50, 60])
    return 1


pair: Annotated[ffi.CData, "edge *"] = ffi.new("edge *", [5, 6])


def held() -> None:
    global numbers, where
    a = numbers
    a[where] += bump()
    print(list(a), where)
    numbers[0] += other_array()
    print(list(a), list(numbers))
    first = pair
    pair.first += other_pair()
    print(first.first, pair.first)
    where = 0
    a[where] += where
    print(list(a))


def names() -> None:
    one = lib.edge_one()
    pp = ffi.new("edge **", one)
    other = ffi.new("edge_P *", {"first": 7, "second": 8})
    print(pp[0].second, other.second, ffi.sizeof("edge"), ffi.sizeof("edge_P"), ffi.sizeof(other[0]))
    print(lib.EDGE_ALL, lib.EDGE_TOP, lib.EDGE_MOST)


def casts() -> None:
    for x in (1e19, -1e19, 1e30, -1.5, float("inf"), float("nan")):
        show(lambda: f'{ffi.cast("uint64_t", x)} {int(ffi.cast("uint64_t", x))}')
        show(lambda: str(ffi.cast("int64_t", x)))
        show(lambda: str(ffi.cast("int", x)))
        show(lambda: str(ffi.cast("char", x)))
        show(lambda: str(ffi.cast("_Bool", x)))
        show(lambda: str(ffi.cast("double", x)))
    for n in (2**70 + 3, -(2**70), 2**1000, 2**5000):
        show(lambda: str(ffi.cast("double", n)))
        show(lambda: str(ffi.cast("float", n)))
        show(lambda: str(ffi.cast("int", n)))
    for k in (0, 5, -3, 9, 7):
        print(ffi.cast("enum edge_color", k), ffi.cast("edge_dir", k))


def enums() -> None:
    print(ffi.cast("enum shade", 0), ffi.cast("enum shade_names", 1), ffi.cast("enum shade_N", 1))
    for k in (0, -2, 3):
        print(ffi.cast("ui_mode", k))
    print(ffi.cast("uintptr_t", 2**64 - 1), ffi.cast("size_t", -1), ffi.cast("intptr_t", -1), ffi.cast("unsigned char", 200))


def memory() -> None:
    text = ffi.new("char[]", b"world")
    b = ffi.buffer(text)
    print(b[0:2**70], b[-(2**70):2], b[2**70:])
    b[0:2**70] = b"WORLD\0"
    print(ffi.string(text))
    flags = ffi.new("bool[2]", [True, False])
    ffi.buffer(flags)[1] = b"\x02"
    show(lambda: str(flags[1]))
    show(lambda: str(list(flags)))
    flag = ffi.new("edge_flag *")
    ffi.buffer(flag)[0] = b"\xff"
    show(lambda: str(flag.on))


def lengths() -> None:
    for n in (-1, -(2**62), -(2**63), 2**62, 2**63 - 1, 2**63, -(2**70), 2**70):
        show(lambda: str(ffi.new("int[]", n)))


def main() -> None:
    other_module_calls_back()
    written_literal()
    held()
    names()
    casts()
    enums()
    memory()
    lengths()


if __name__ == "__main__":
    main()
