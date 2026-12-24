# error: 7:19: ffi.gc(): the destructor takes one pointer and returns nothing, a number or a pointer
from _mod import ffi, lib


def main() -> None:
    p = lib.open_box()
    q = ffi.gc(p, lib.sum)
    print(q == p)


if __name__ == "__main__":
    main()
