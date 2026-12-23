# error: 6:22: initializer for ctype 'char *' must be a cdata pointer, not NoneType
from _mod import ffi, lib


def main() -> None:
    print(lib.length(None))


if __name__ == "__main__":
    main()
