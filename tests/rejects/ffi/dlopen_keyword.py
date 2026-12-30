# error: 7:11: cdata 'int(*)(int, int)' takes no keyword arguments
from _dl import ffi


def main() -> None:
    lib = ffi.dlopen("x")
    print(lib.add(1, b=2))


if __name__ == "__main__":
    main()
