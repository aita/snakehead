# error: 7:11: cdata 'int *' has no attribute 'value'
from _mod import ffi, lib


def main() -> None:
    p = ffi.new("int *")
    print(p.value)


if __name__ == "__main__":
    main()
