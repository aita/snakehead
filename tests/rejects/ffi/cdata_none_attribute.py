# error: 6:11: ffi has no attribute nothing
from _mod import ffi, lib


def main() -> None:
    print(ffi.nothing)


if __name__ == "__main__":
    main()
