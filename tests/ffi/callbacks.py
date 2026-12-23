"""snakehead.ffi: functions of the program that C calls (extern "Python"), compiled and under
CPython's cffi (tests/ffi_test.py compares the output, and what the exceptions print). A
cdata's hint says its C type, as the cdef does, or is Any."""
from typing import Annotated, Any

from _tiny_callbacks import ffi, lib


class Log:
    def __init__(self) -> None:
        self.lines: list[str] = []


log = Log()


@ffi.def_extern()
def on_visit(value: int, data: Any) -> int:
    if data == ffi.NULL:
        return value
    counts = ffi.cast("int *", data)
    counts[value % 2] += value
    return 1


@ffi.def_extern()
def by_last_digit(a: Annotated[ffi.CData, "int *"], b: Annotated[ffi.CData, "const int *"]) -> int:
    order: int = a[0] % 10 - b[0] % 10
    return order


@ffi.def_extern()
def on_mix(a: float, b: float, c: bool, d: bytes, e: int) -> float:
    log.lines.append(f"mix {a} {b} {c} {d!r} {e}")
    return a + b


@ffi.def_extern(name="on_event")
def event(name: Any) -> None:
    text = ffi.string(name).decode()
    log.lines.append(text)
    if text == "bad":
        raise ValueError("a bad event")
    if text == "index":
        print(log.lines[99])


@ffi.def_extern()
def on_pair(p: Any, q: Any) -> Any:
    q.x += p.x
    r = ffi.new("tiny_pair *", {"x": p.y, "y": q.y})
    return r[0]


label = ffi.new("char[]", b"a label")


@ffi.def_extern()
def on_name() -> Annotated[ffi.CData, "char *"]:
    if len(log.lines) > 1:
        return label
    return ffi.NULL


@ffi.def_extern(error=-7)
def on_small(x: int) -> int:
    if x < 0:
        raise KeyError(x)
    return x * 100


@ffi.def_extern()
def on_exported(x: int) -> int:
    return x * 3


@ffi.def_extern()
def on_nested(depth: int) -> int:
    return lib.helper_nested(depth) + 1


@ffi.def_extern()
def on_mode(m: int) -> int:
    return lib.CB_OFF if m == lib.CB_ON else lib.CB_ON


def main() -> None:
    print(lib.tiny_each(5, lib.on_visit, ffi.NULL))
    counts = ffi.new("int[2]")
    print(lib.tiny_each(10, lib.on_visit, counts), list(counts))
    xs = ffi.new("int[]", [31, 12, 55, 24, 3])
    lib.tiny_sort(xs, len(xs), lib.by_last_digit)
    print(list(xs))
    print(lib.helper_name())
    print(lib.helper_mix(), log.lines)
    lib.helper_event(b"ping", 2)
    lib.helper_event(b"bad", 1)
    lib.helper_event(b"index", 1)
    try:
        lib.helper_event(b"bad", 1)
        print(log.lines[50])
    except IndexError as e:
        print("the caller's own:", e)
    print(log.lines, lib.helper_name(), lib.helper_pair(3))
    print(lib.helper_undefined())
    print(lib.helper_small(1), lib.helper_small(-1), lib.helper_small(2))
    print(lib.helper_mode(0), lib.helper_mode(1))
    print(lib.helper_exported(5), lib.helper_nested(4))
    print(lib.on_visit != ffi.NULL, lib.on_visit == lib.on_visit)
    visit = ffi.new("tiny_visit *", lib.on_visit)
    print(lib.tiny_each(4, visit[0], ffi.NULL))


if __name__ == "__main__":
    main()
