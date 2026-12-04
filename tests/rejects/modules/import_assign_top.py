# error: 3:1: N is both imported (line 2) and assigned at the module's top
from lib.late_obj import N
N = 2


def main() -> None:
    print(N)


if __name__ == "__main__":
    main()
