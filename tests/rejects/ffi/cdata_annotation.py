# error: 6:8: ffi.CData alone does not say the C type: write Annotated[ffi.CData, "int *"]
from _mod import ffi, lib


def main() -> None:
    p: ffi.CData = ffi.new("int *")
    print(p)


if __name__ == "__main__":
    main()
