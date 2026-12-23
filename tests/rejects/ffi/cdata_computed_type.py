# error: 7:17: ffi.new() takes the C type as a literal string
from _mod import ffi, lib


def main() -> None:
    t = "int *"
    b = ffi.new(t)
    print(b)


if __name__ == "__main__":
    main()
