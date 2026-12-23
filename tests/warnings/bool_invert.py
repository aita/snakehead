"""~ on a bool: the int's inverted bits, as in CPython, which also prints a DeprecationWarning."""


def main(flag: bool) -> None:
    print(~flag, ~True)


main(False)
