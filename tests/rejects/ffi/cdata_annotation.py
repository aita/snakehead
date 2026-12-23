# error: 6:8: ffi.CData as an annotation is not supported yet
from _mod import ffi, lib


def main() -> None:
    p: ffi.CData = ffi.new("int *")
    print(p)


if __name__ == "__main__":
    main()
