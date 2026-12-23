# error: 7:11: expected int, got str
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("point *")
    p.x = "a"


if __name__ == "__main__":
    main()
