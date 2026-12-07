# error: 3:42: with_traceback() takes a traceback or None, not int
def main() -> None:
    raise ValueError("v").with_traceback(3)


main()
