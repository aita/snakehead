"""A module that imports itself: a cycle of one. CPython finds it in sys.modules,
partly initialised, and loner.once is bound by the time twice() runs."""
import loner


def main() -> None:
    print(loner.twice(4))


if __name__ == "__main__":
    main()
