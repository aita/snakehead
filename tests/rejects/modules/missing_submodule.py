# error: 2:1: no module lib.absent beside the program (lib/absent.py)
from lib.absent import thing


def main() -> None:
    print(thing())


if __name__ == "__main__":
    main()
