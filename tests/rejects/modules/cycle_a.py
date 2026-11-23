# error: 2:8: circular import: cycle_a imports cycle_b imports cycle_a
import cycle_b


def ping() -> int:
    return cycle_b.pong() + 1


def main() -> None:
    print(ping())


if __name__ == "__main__":
    main()
