# error: 7:11: int is not callable
from _dl import ffi


def main() -> None:
    lib = ffi.dlopen("x")
    print(lib.LIMIT())


if __name__ == "__main__":
    main()
