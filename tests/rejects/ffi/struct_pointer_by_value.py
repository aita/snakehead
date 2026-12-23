# error: 7:20: initializer for ctype 'struct point' must be a list or tuple or dict or struct-cdata, not cdata 'struct point *'
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("point *")
    print(lib.norm(p))


if __name__ == "__main__":
    main()
