# error: 6:11: unknown function _secret
from lib.helpers import *


def main() -> None:
    print(_secret(), double(1))


if __name__ == "__main__":
    main()
