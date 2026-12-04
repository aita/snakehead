# error: 2:1: binding __name__ at a module's top (an assignment, import, def or class) is not supported
# (at lib/renamed.py:2:1) an imported module assigning its __name__: lib.renamed.__name__ would
# no longer be the constant
import lib.renamed


def main() -> None:
    print(lib.renamed.__name__, lib.renamed.who())


if __name__ == "__main__":
    main()
