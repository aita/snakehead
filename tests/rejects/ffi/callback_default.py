# error: 8:1: plain parameters without defaults
from typing import Any

from _mod import ffi, lib


@ffi.def_extern()
def visit(value: int, data: Any = None) -> int:
    return value


def main() -> None:
    print(lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
