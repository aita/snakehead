from _m import ffi, lib


def main() -> None:
    print(lib.cbrt(27.0))
    exponent = ffi.new("int *")
    print(lib.frexp(40.0, exponent), exponent[0])


if __name__ == "__main__":
    main()
