# error: 2:1: cffi's FFI is used in a build file
from cffi import FFI

def main() -> None:
    print(1)


if __name__ == "__main__":
    main()
