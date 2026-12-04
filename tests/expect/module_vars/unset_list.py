# expect: NameError: name 'L' is not defined
# expect-line: 13
# expect-cpython: NameError
"""A module variable the top assigns only on one path, read by a function where the top left it
unassigned: CPython's NameError at the read (it was a null list before review)."""
import sys

if len(sys.argv) > 5:
    L: list[int] = [1]


def main() -> None:
    print(len(L))


if __name__ == "__main__":
    main()
