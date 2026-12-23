# error: 7:2: write @ffi.def_extern(), with the parentheses
from typing import Any

from _mod import ffi, lib


@ffi.def_extern
def visit(value: int, data: Any) -> int:
    return value


def main() -> None:
    print(lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
