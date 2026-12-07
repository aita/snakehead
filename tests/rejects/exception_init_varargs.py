# error: 8:11: Many() through *parts: an exception class whose __init__ takes *args is not supported yet
class Many(Exception):
    def __init__(self, *parts: str) -> None:
        self.parts = parts


def main() -> None:
    raise Many("a", "b")


main()
