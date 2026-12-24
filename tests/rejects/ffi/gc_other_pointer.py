# error: 7:19: lib.length takes a 'char *', not cdata 'struct box *'
from _mod import ffi, lib


def main() -> None:
    p = lib.open_box()
    q = ffi.gc(p, lib.length)
    print(q == p)


if __name__ == "__main__":
    main()
