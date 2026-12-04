# error: 4:1: N is both imported (line 2) and assigned at the module's top
from lib.late_obj import N
Y = N + 1
N = 5


def main() -> None:
    print(Y, N)


if __name__ == "__main__":
    main()
