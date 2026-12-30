# error: 7:11: cdata 'int(*)(double)' cannot be called here
from _dl import ffi


def main() -> None:
    lib = ffi.dlopen("x")
    print(lib.last_hook()(1.0))


if __name__ == "__main__":
    main()
