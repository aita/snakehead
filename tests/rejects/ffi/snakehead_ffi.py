# error: 2:1: snakehead.ffi follows cffi's API mode
from snakehead.ffi import CDLL, c_int

def main() -> None:
    print(1)


if __name__ == "__main__":
    main()
