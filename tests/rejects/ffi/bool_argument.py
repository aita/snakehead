# error: 6:20: expected bool, got int
from _mod import ffi, lib


def main() -> None:
    print(lib.flip(1))


if __name__ == "__main__":
    main()
