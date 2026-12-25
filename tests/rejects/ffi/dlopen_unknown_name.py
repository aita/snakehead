# error: 7:11: cffi library '_dl' has no function, constant or global variable named 'sub'
from _dl import ffi


def main() -> None:
    lib = ffi.dlopen("x")
    print(lib.sub(1, 2))


if __name__ == "__main__":
    main()
