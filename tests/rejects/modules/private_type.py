# error: 6:5: module private_type uses _Hidden of module lib.hidden, which is private there
from lib.hidden import make


def main() -> None:
    h = make()
    print(h.n)


if __name__ == "__main__":
    main()
