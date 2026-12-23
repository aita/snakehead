# error: 7:17: onerror= is not supported yet
from typing import Any

from _mod import ffi, lib


@ffi.def_extern(onerror=None)
def visit(value: int, data: Any) -> int:
    return value


def main() -> None:
    print(lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
