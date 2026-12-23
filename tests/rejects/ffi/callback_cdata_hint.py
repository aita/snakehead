# error: 8:29: the cdef says data is a cdata 'void *': write Annotated[ffi.CData, "void *"]
from typing import Any

from _mod import ffi, lib


@ffi.def_extern()
def visit(value: int, data: int) -> int:
    return value


def main() -> None:
    print(lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
