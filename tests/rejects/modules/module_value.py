# error: 6:11: module helpers (lib.helpers) is used as a value
from lib import helpers


def main() -> None:
    print(helpers)


if __name__ == "__main__":
    main()
