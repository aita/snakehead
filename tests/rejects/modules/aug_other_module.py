# error: 6:5: assigning another module's name (late_obj.N += ...) is not supported yet
from lib import late_obj


def main() -> None:
    late_obj.N += 1
    print(late_obj.N)


if __name__ == "__main__":
    main()
