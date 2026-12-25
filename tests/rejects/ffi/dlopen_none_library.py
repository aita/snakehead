# error: 14:11: this value may be None: test `is not None` first
from typing import Annotated, Any

from _dl import ffi


def opened() -> Annotated[Any, ffi.dlopen] | None:
    return None



def main() -> None:
    lib = opened()
    print(lib.add(1, 2))


if __name__ == "__main__":
    main()
