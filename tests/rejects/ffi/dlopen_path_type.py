# error: 6:22: ffi.dlopen() takes a path (a str), or None
from _dl import ffi


def main() -> None:
    print(ffi.dlopen(b"x"))


if __name__ == "__main__":
    main()
