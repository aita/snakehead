# error: 2:25: module lib.helpers has no name nothing
from lib.helpers import nothing


def main() -> None:
    print(nothing())


if __name__ == "__main__":
    main()
