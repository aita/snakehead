# error: 6:5: assigning another module's name (late_obj.P = ...) is not supported yet
from lib import late_obj


def main() -> None:
    late_obj.P = late_obj.Obj()
    print(late_obj.P.v)


if __name__ == "__main__":
    main()
