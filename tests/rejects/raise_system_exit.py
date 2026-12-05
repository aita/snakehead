# error: 3:11: raising SystemExit is not supported yet (CPython would end the program with its code, without a traceback)
def main() -> None:
    raise SystemExit(3)


main()
