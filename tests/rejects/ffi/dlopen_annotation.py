# error: 7:27: ffi.dlopen is of a module whose build file has
from typing import Annotated, Any

from _mod import ffi


def f(lib: Annotated[Any, ffi.dlopen]) -> None:
    print(lib is None)


if __name__ == "__main__":
    f(None)
