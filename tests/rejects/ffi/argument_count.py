# error: 6:11: takes 2 arguments (1 given)
from _mod import ffi, lib


def main() -> None:
    print(lib.add(1))


if __name__ == "__main__":
    main()
