# error: 6:17: cannot instantiate ctype 'struct box' of unknown size
from _mod import ffi, lib


def main() -> None:
    b = ffi.new("box *")
    print(b)


if __name__ == "__main__":
    main()
