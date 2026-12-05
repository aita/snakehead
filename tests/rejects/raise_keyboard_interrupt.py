# error: 7:11: raising KeyboardInterrupt is not supported yet (CPython would end the program as interrupted)
class Stop(KeyboardInterrupt):
    pass


def main() -> None:
    raise Stop()


main()
