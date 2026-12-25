# error: 6:27: ffi.dlopen(): the flags are not supported yet
from _dl import ffi


def main() -> None:
    print(ffi.dlopen("x", 2))


if __name__ == "__main__":
    main()
