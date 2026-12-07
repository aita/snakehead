# error: 3:32: exception causes must derive from BaseException (not int)
def main() -> None:
    raise ValueError("v") from 3


main()
