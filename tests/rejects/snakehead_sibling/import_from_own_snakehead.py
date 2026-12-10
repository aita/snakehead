# error: 3:1: from snakehead import ...: a module of the program is named snakehead (snakehead/__init__.py), the name of Snakehead's support package, which it would hide: rename it
"""A package of the program named snakehead (beside it, holding VALUE): renamed, as a module named concurrent must be."""
from snakehead import VALUE


def main() -> None:
    print(VALUE)


if __name__ == "__main__":
    main()
