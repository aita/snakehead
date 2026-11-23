# error: 2:8: circular import: cycle_b imports cycle_a imports cycle_b
import cycle_a


def pong() -> int:
    return 1


def main() -> None:
    print(pong(), cycle_a.ping())


if __name__ == "__main__":
    main()
