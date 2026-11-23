"""The program tests/cache_test.py builds, edits and builds again."""
from animals import Animal, count_legs
from chorus import chorus
from util import scale

# (subclasses)


def main() -> None:
    xs = [Animal("cow"), Animal("hen")]
    print(chorus(xs), count_legs(xs), scale(21))


if __name__ == "__main__":
    main()
