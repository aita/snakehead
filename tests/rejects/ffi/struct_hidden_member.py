# error: 7:11: that the cdef declares (its members end with ...;)
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("struct part *")
    print(p.size)


if __name__ == "__main__":
    main()
