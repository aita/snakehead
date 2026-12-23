# error: 8:18: the cdef says value is 'int', which is int in Python
from typing import Any

from _mod import ffi, lib


@ffi.def_extern()
def visit(value: str, data: Any) -> int:
    return 1


def main() -> None:
    print(lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
