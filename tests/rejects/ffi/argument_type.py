# error: 6:20: expected float, got str
from _mod import ffi, lib


def main() -> None:
    print(lib.half("1"))


if __name__ == "__main__":
    main()
