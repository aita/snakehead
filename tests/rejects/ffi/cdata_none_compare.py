# error: 7:11: a cdata never equals None: a null pointer is ffi.NULL
from _mod import ffi, lib


def main() -> None:
    b = lib.open_box()
    print(b == None)


if __name__ == "__main__":
    main()
