# error: 3:1: binding __name__ at a module's top (an assignment, import, def or class) is not supported
# a def named __name__ replaces the module's name in CPython
def __name__() -> str:
    return "f"


def main() -> None:
    print("x")


if __name__ == "__main__":
    main()
