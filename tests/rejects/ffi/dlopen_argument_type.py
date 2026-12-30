# error: 7:19: expected int, got str
from _dl import ffi


def main() -> None:
    lib = ffi.dlopen("x")
    print(lib.add("1", 2))


if __name__ == "__main__":
    main()
