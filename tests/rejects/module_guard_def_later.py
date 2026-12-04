# error: 7:1: main() calls later, which is defined only later in the module's top (line 11)
def main() -> None:
    print(later())


# CPython raises NameError here: the guard calls main() before later's def runs
if __name__ == "__main__":
    main()


def later() -> int:
    return 1
