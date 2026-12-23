# error: 8:1: visit takes 2 arguments: int visit(int, void *)
from typing import Any

from _mod import ffi, lib


@ffi.def_extern()
def visit(value: int) -> int:
    return value


def main() -> None:
    print(lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
