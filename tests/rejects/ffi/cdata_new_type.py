# error: 6:17: expected a pointer or array ctype, got 'int'
from _mod import ffi, lib


def main() -> None:
    b = ffi.new("int")
    print(b)


if __name__ == "__main__":
    main()
