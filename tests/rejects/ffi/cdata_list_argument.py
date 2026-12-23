# error: 6:19: a list for a 'int *' argument is not supported
from _mod import ffi, lib


def main() -> None:
    print(lib.sum([1, 2], 2))


if __name__ == "__main__":
    main()
