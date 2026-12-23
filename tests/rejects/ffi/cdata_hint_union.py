# error: 7:10: cdata 'int *' and cdata 'char *' in a union
from typing import Annotated

from _mod import ffi, lib


def f(p: Annotated[ffi.CData, "int *"] | Annotated[ffi.CData, "char *"]) -> None:
    lib.reset()


def main() -> None:
    f(ffi.NULL)


if __name__ == "__main__":
    main()
