# error: 2:8: import nowhere: only math, random, sys, time and host APIs (stubs in snakehead.build) can be imported, besides the program's own modules
import nowhere


def main() -> None:
    print(nowhere.f())


if __name__ == "__main__":
    main()
