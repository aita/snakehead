# error: 7:22: string(): unexpected cdata 'int *' argument
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("int *")
    print(ffi.string(p))


if __name__ == "__main__":
    main()
