# error: 6:9: module lib can only be used as module.name
from _mod import ffi, lib


def main() -> None:
    m = lib
    print(m)


if __name__ == "__main__":
    main()
