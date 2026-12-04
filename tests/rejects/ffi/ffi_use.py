# error: 6:9: comes step 2
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("int *")
    print(p)


if __name__ == "__main__":
    main()
