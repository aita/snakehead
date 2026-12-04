# error: 2:8: import _mod: write `from _mod import ffi, lib`
import _mod

def main() -> None:
    print(1)


if __name__ == "__main__":
    main()
