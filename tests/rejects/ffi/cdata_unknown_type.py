# error: 6:17: C type: unknown type nothing_t
from _mod import ffi, lib


def main() -> None:
    b = ffi.new("nothing_t *")
    print(b)


if __name__ == "__main__":
    main()
