# expect: fatal: script code received an object of a type it cannot see
"""A host object whose type script code cannot see (its snakehead::gc::Type has no extension pointer),
passed to script code as a type it can: debug builds stop where its type is read."""
from hidden import make


def main() -> None:
    s = make()
    print("made one")
    print(type(s).__name__)


if __name__ == "__main__":
    main()
