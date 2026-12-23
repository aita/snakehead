# error: 8:50: the cdef says data is 'void *', not 'char *'
from typing import Annotated

from _mod import ffi, lib


@ffi.def_extern()
def visit(value: int, data: Annotated[ffi.CData, "char *"]) -> int:
    return value


def main() -> None:
    print(lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
