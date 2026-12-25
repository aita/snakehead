# error: 2:22: the module _dl has no lib
from _dl import ffi, lib


def main() -> None:
    print(ffi, lib)


if __name__ == "__main__":
    main()
