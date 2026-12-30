# error: 6:17: ffi.dlclose() takes what ffi.dlopen gave, not cdata
from _dl import ffi


def main() -> None:
    ffi.dlclose(ffi.new("int *"))


if __name__ == "__main__":
    main()
