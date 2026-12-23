# error: 6:8: unknown type cdata_int_P
from _mod import ffi, lib


def main() -> None:
    p: cdata_int_P = ffi.new("int *")
    print(p)


if __name__ == "__main__":
    main()
