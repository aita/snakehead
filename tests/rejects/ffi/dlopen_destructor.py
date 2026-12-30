# error: 7:33: ffi.gc(): the destructor takes one pointer
from _dl import ffi


def main() -> None:
    lib = ffi.dlopen("x")
    print(ffi.gc(lib.open_it(), lib.close_two))


if __name__ == "__main__":
    main()
