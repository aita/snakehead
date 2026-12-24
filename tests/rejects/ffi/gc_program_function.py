# error: 12:32: ffi.gc() takes a C function as its destructor, lib.NAME
from typing import Any

from _mod import ffi, lib


def close(p: Any) -> None:
    print("closed")


def main() -> None:
    q = ffi.gc(lib.open_box(), close)
    print(q == ffi.NULL)


if __name__ == "__main__":
    main()
