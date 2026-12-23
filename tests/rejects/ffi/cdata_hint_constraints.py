# error: 7:10: two cdata as constraints of a type parameter are not supported
from typing import Annotated

from _mod import ffi, lib


def f[T: (Annotated[ffi.CData, "int *"], Annotated[ffi.CData, "char *"])](p: T) -> None:
    lib.reset()


def main() -> None:
    f(ffi.new("int *"))


if __name__ == "__main__":
    main()
