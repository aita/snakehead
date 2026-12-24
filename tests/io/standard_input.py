"""input(), sys.stdin by its lines and whole, and the end of the input."""

import sys
from sys import stdin


def main() -> None:
    name = input("name? ")
    print("hello", name)
    n = int(input())
    print(n + 1, repr(input("")))
    for line in sys.stdin:
        print("line", repr(line))
        break
    print(repr(stdin.readline()), sys.stdin.read())
    try:
        input("more? ")
    except EOFError as e:
        print("eof", e)


main()
