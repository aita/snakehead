# error: 7:11: cdata 'struct box *' cannot be indexed
from _mod import ffi, lib


def main() -> None:
    b = lib.open_box()
    print(b[0])


if __name__ == "__main__":
    main()
