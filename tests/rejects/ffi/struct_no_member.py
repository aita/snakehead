# error: 7:11: cdata 'struct point *' has no field 'z'
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("point *")
    print(p.z)


if __name__ == "__main__":
    main()
