# error: 6:37: ctype 'struct point' has no field 'z'
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("point *", {"x": 1, "z": 2})
    print(p)


if __name__ == "__main__":
    main()
