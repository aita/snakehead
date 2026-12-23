# error: 7:2: no 'extern "Python"' function with this name
from typing import Any

from _mod import ffi, lib


@ffi.def_extern()
def visits(value: int, data: Any) -> int:
    return value


def main() -> None:
    print(lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
