# error: 7:11: hasattr() and getattr() of a library of _dl are not supported: write its .add
from _dl import ffi


def main() -> None:
    lib = ffi.dlopen("x")
    print(hasattr(lib, "add"))


if __name__ == "__main__":
    main()
