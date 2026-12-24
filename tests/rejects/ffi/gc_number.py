# error: 6:16: ffi.gc() takes a pointer or array cdata, not cdata 'int'
from _mod import ffi, lib


def main() -> None:
    q = ffi.gc(ffi.cast("int", 3), lib.length)
    print(q)


if __name__ == "__main__":
    main()
