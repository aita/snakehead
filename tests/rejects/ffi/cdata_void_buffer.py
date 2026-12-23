# error: 7:22: don't know the size pointed to by 'void *'
from _mod import ffi, lib


def main() -> None:
    p = ffi.cast("void *", 0)
    print(ffi.buffer(p))


if __name__ == "__main__":
    main()
