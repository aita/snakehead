# error: 1:24: cannot import name thing from lib.loop_a: the modules of an import cycle import it from each other
from lib.loop_a import thing


def main() -> None:
    print(thing)


if __name__ == "__main__":
    main()
