# error: 3:1: binding __name__ at a module's top (an assignment, import, def or class) is not supported (a compile-time difference
# the run module's own __name__ too: the main guard and m.__name__ read the constant
__name__: str = "renamed"


def main() -> None:
    print(__name__)


if __name__ == "__main__":
    main()
