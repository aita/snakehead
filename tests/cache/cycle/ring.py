"""An import cycle the build cache test edits (tests/cache_test.py): left and right import each
other."""
import left


def main() -> None:
    print(left.greet("ring"))


if __name__ == "__main__":
    main()
