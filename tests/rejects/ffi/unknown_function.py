# error: 6:11: declares no function nope
from _mod import ffi, lib


def main() -> None:
    print(lib.nope(1))


if __name__ == "__main__":
    main()
