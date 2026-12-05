# error: 2:8: cycle_a imports cycle_b, the program's first module, by its name: CPython would run that module a second time
import cycle_a


def pong() -> int:
    return 1


def main() -> None:
    print(pong(), cycle_a.ping())


if __name__ == "__main__":
    main()
