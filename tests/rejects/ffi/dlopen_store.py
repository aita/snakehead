# error: 7:5: unsupported assignment target
from _dl import ffi


def main() -> None:
    lib = ffi.dlopen("x")
    lib.LIMIT = 4


if __name__ == "__main__":
    main()
