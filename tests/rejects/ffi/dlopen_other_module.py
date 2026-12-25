# error: 6:11: ffi.dlopen(): the program links the libraries of _mod
from _mod import ffi


def main() -> None:
    print(ffi.dlopen("x"))


if __name__ == "__main__":
    main()
