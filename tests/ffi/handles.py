"""snakehead.ffi: ffi.new_handle and ffi.from_handle, a callback's state given to it through C
(tests/ffi_test.py compares with CPython's cffi)."""

from typing import Annotated, Any, TypeAlias

from _tiny_callbacks import ffi, lib

Handle: TypeAlias = Annotated[ffi.CData, "void *"]


class Total:
    def __init__(self, name: str) -> None:
        self.name = name
        self.sum = 0


@ffi.def_extern()
def on_visit(value: int, data: Any) -> int:
    state: object = ffi.from_handle(data)
    if isinstance(state, Total):
        state.sum += value
    elif isinstance(state, list):
        state.append(value)
    elif isinstance(state, str):
        print("visited", state, value)
    return 0


def attempt(what: str, p: Handle) -> None:
    try:
        ffi.from_handle(p)
    except RuntimeError as e:
        print(what, e)


def kept(name: str) -> Handle:
    return ffi.new_handle(Total(name))


def main() -> None:
    a, b = Total("a"), Total("b")
    first, second = ffi.new_handle(a), ffi.new_handle(b)
    lib.tiny_each(5, lib.on_visit, first)
    lib.tiny_each(3, lib.on_visit, second)
    lib.tiny_each(4, lib.on_visit, first)
    print(a.sum, b.sum, first == second)
    again = ffi.new_handle(a)
    print(again == first, ffi.from_handle(again) is a, ffi.from_handle(ffi.cast("void *", first)) is a)
    items: list[Any] = []
    h = ffi.new_handle(items)
    lib.tiny_each(3, lib.on_visit, h)
    print(len(items), sum([x for x in items if isinstance(x, int)]))
    first_items = ffi.from_handle(ffi.new_handle([1, "two"]))
    print(isinstance(first_items, list), isinstance(ffi.from_handle(ffi.new_handle([])), list))
    text = ffi.new_handle("text")
    lib.tiny_each(1, lib.on_visit, text)
    attempt("NULL", ffi.NULL)
    many = [kept(str(k)) for k in range(300)]
    names = 0
    for p in many:
        state: object = ffi.from_handle(p)
        if isinstance(state, Total):
            names += int(state.name)
    print(names)


main()
