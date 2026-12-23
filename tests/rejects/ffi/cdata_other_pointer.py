# error: 7:19: initializer for ctype 'int *' must be a pointer to same type, not cdata 'char[4]'
from _mod import ffi, lib


def main() -> None:
    s = ffi.new("char[4]")
    print(lib.sum(s, 4))
    print(lib)


if __name__ == "__main__":
    main()
