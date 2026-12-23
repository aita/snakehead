# error: 13:2: def_extern() on a decorated function is not supported
from collections.abc import Callable
from typing import Any

from _mod import ffi, lib


def deco(f: Callable[[int, Any], int]) -> Callable[[int, Any], int]:
    return f


@deco
@ffi.def_extern()
def visit(value: int, data: Any) -> int:
    return 1


def main() -> None:
    print(lib.sum(ffi.NULL, 0))


if __name__ == "__main__":
    main()
