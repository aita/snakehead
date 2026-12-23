# error: 7:23: error= is a literal of the C result's type, 'int'
from typing import Any

from _mod import ffi, lib


@ffi.def_extern(error="x")
def visit(value: int, data: Any) -> int:
    return value


def main() -> None:
    print(lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
