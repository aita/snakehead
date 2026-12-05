# error: 2:8: cycle_b imports cycle_a, the program's first module, by its name: CPython would run that module a second time
import cycle_b


def ping() -> int:
    return cycle_b.pong() + 1


def main() -> None:
    print(ping())


if __name__ == "__main__":
    main()
