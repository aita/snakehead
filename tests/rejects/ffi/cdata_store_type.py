# error: 7:12: expected int, got str
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("int *")
    p[0] = "a"


if __name__ == "__main__":
    main()
