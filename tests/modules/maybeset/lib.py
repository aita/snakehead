import sys

if len(sys.argv) > 50:
    late = 5
    word = "w"


def get() -> int:
    return late


def bump() -> None:
    global late
    late = 7
