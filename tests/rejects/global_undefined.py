# error: 5:5: global COUNT: COUNT is not a variable of this module; give it a value at the module's top (COUNT: T = ...), so that it has a type


def start() -> None:
    global COUNT
    COUNT = 1


def main() -> None:
    start()


if __name__ == "__main__":
    main()
