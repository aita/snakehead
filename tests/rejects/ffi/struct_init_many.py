# error: 6:28: too many initializers for 'struct point' (got 4)
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("point *", [1, 2, b"n", 4])
    print(p)


if __name__ == "__main__":
    main()
