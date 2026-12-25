# error: 7:11: cdata 'int(*)(int, int)' expects 2 arguments, got 1
from _dl import ffi


def main() -> None:
    lib = ffi.dlopen("x")
    print(lib.add(1))


if __name__ == "__main__":
    main()
