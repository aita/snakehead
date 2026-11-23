# error: 2:25: _secret is private to module lib.helpers
from lib.helpers import _secret, double


def main() -> None:
    print(double(_secret()))


if __name__ == "__main__":
    main()
