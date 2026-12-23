# error: 7:5: cdata 'struct point *' has no field 'z'
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("point *")
    p.z = 1


if __name__ == "__main__":
    main()
