# error: 7:11: no *args
from _mod import ffi, lib


def main() -> None:
    xs = [1, 2]
    print(lib.add(*xs))


if __name__ == "__main__":
    main()
