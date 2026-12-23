# error: 6:9: ffi.typeof is not supported yet
from _mod import ffi, lib


def main() -> None:
    p = ffi.typeof("int *")
    print(p)


if __name__ == "__main__":
    main()
