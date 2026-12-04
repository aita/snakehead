# error: 6:11: takes no keyword arguments
from _mod import ffi, lib


def main() -> None:
    print(lib.add(a=1, b=2))


if __name__ == "__main__":
    main()
