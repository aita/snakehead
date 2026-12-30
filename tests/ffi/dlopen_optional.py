"""snakehead.ffi: an optional library, by ffi.dlopen (tests/ffi_test.py): the program runs without it too, as it does on a
system whose programs load none."""
import os
from typing import Annotated, Any, TypeAlias

from _tiny_dl import ffi

Tiny: TypeAlias = Annotated[Any, ffi.dlopen]


def opened(path: str | None, tell: bool = True) -> Tiny | None:
    try:
        return ffi.dlopen(path)
    except OSError as e:
        if tell:
            print("without", type(e).__name__)
        return None


def main() -> None:
    lib = opened(os.environ.get("TINY_LIBRARY", "tiny"))
    print(lib.tiny_add_i32(40, 2) if lib is not None else 42)
    if lib is not None:
        ffi.dlclose(lib)
    print(opened("no_such_library") is None)
    everything = opened(None, False)   # (Windows has no such library)
    print("end" if everything is None else "end")


if __name__ == "__main__":
    main()
