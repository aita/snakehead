# error: 6:9: can only be called here
from _mod import ffi, lib


def main() -> None:
    f = lib.add
    print(f(1, 2))


if __name__ == "__main__":
    main()
