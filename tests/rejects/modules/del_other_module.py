# error: 6:9: deleting another module's name (del late_obj.P) is not supported yet
from lib import late_obj


def main() -> None:
    del late_obj.P


if __name__ == "__main__":
    main()
