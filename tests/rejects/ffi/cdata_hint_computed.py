# error: 10:31: Annotated[ffi.CData, ...] takes the C type as a literal string
from typing import Annotated

from _mod import ffi, lib


INTS = "int *"


def f(p: Annotated[ffi.CData, INTS]) -> None:
    lib.reset()


def main() -> None:
    f(ffi.NULL)


if __name__ == "__main__":
    main()
