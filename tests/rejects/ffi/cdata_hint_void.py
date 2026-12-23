# error: 7:37: no cdata has the C type 'void'
from typing import Annotated

from _mod import ffi, lib


def nothing(p: Annotated[ffi.CData, "void"]) -> None:
    lib.reset()


def main() -> None:
    nothing(ffi.NULL)


if __name__ == "__main__":
    main()
