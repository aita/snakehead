"""`from m import *` while m is still initialising (PR 4c): CPython binds only the names m
has bound so far, which Snakehead does not follow, so cpp and build reject it."""
import st_a


def main() -> None:
    print(st_a.total())


if __name__ == "__main__":
    main()
