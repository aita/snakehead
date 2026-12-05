# error: 4:5: lib.vt_a.x is not known yet here: module lib.vt_a and this one import each other
import lib.vt_a


def main() -> None:
    print(lib.vt_a.x)


if __name__ == "__main__":
    main()
