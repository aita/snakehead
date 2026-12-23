# error: 7:11: the cdef does not declare the members of struct box
from _mod import ffi, lib


def main() -> None:
    b = lib.open_box()
    print(b.size)


if __name__ == "__main__":
    main()
