# error: 3:8: circular import: self_import imports self_import
# a module importing itself: only a package's __init__.py may name itself (from . import sub)
import self_import


def main() -> None:
    print(self_import.__name__)


if __name__ == "__main__":
    main()
