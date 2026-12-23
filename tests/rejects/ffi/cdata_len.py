# error: 7:11: cdata 'int *' has no len()
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("int *")
    print(len(p))


if __name__ == "__main__":
    main()
