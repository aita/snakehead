# error: 3:1: binding __name__ at a module's top (an assignment, import, def or class) is not supported
# an import binding __name__ replaces the module's name in CPython
from math import sqrt as __name__


def main() -> None:
    print(sqrt(4.0))


if __name__ == "__main__":
    main()
