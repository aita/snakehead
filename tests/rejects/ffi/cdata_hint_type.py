# error: 12:17: expected cdata 'int *', got cdata 'char *'
from typing import Annotated

from _mod import ffi, lib


def first(p: Annotated[ffi.CData, "int *"]) -> int:
    return int(p[0])


def main() -> None:
    print(first(ffi.new("char *", b"c")), lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
