# error: 7:34: no cdata has the C type 'int(int)': write a pointer to the function, 'int(*)(int)'
from typing import Annotated

from _mod import ffi, lib


def call(f: Annotated[ffi.CData, "int(int)"]) -> None:
    lib.reset()


def main() -> None:
    call(ffi.NULL)


if __name__ == "__main__":
    main()
