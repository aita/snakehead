# error: 9:12: expected int, got str
from typing import Any

from _mod import ffi, lib


@ffi.def_extern()
def visit(value: int, data: Any) -> int:
    return "a"


def main() -> None:
    print(lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
