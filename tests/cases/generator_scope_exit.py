"""A generator that a named variable still holds when its function returns is not closed at
that return (SPEC.md 8.1 item 1): `g = gen()` and `break` out of `for x in g`. CPython
closes it as the frame's last reference goes, when `main` returns, and prints "closed" there,
before "module end"; Snakehead has no reference counting, so it closes it at the program's end,
after "module end" (corpus_test's KNOWN_STDOUT pins both). A loop whose only iterator is the
generated object (`for x in gen()`) closes at once, as CPython does (5.2 A8)."""
from collections.abc import Iterator


def gen() -> Iterator[int]:
    try:
        yield 1
        yield 2
    finally:
        print("closed")


def main() -> None:
    g = gen()
    for x in g:
        break
    print("after loop")


if __name__ == "__main__":
    main()
    # CPython printed "closed" before this line, when main returned; Snakehead prints it after,
    # at the program's end.
    print("module end")
