"""snakehead.ffi: an address that is no live handle's given to ffi.from_handle (tests/ffi_test.py; CPython's
cffi ends the process)."""

from typing import Annotated, Any, TypeAlias

from _tiny_callbacks import ffi

Handle: TypeAlias = Annotated[ffi.CData, "void *"]


class State:
    def __init__(self, n: int) -> None:
        self.n = n


def told(p: Handle) -> str:
    try:
        state: object = ffi.from_handle(p)
        return "alive" if isinstance(state, State) else "another"
    except RuntimeError as e:
        return str(e)


def address(n: int) -> Handle:
    """Of a handle that nothing keeps."""
    p = ffi.new("void **", ffi.new_handle(State(n)))
    return p[0]


def main() -> None:
    kept = ffi.new_handle(State(1))
    print(told(ffi.cast("void *", kept)))
    print(told(ffi.cast("void *", 64)))
    print(told(ffi.cast("void *", ffi.new("int[4]"))))
    gone = [address(k) for k in range(200)]
    held: list[Any] = []
    for k in range(3000):
        held = [k, held] if k % 50 else []
    dead = len([p for p in gone if told(p) != "alive"])
    print("collected" if dead > 150 else f"{dead} of 200 collected", told(kept))


main()
