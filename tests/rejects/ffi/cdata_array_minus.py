# error: 7:11: cannot subtract cdata 'int[2]' and cdata 'int *'
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("int[2]")
    print(p - (p + 1))


if __name__ == "__main__":
    main()
