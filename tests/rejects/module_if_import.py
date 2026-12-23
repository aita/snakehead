# error: 6:5: an import inside an if, loop, try or with is not supported
# a standard module inside an if at the top
import sys

if len(sys.argv) > 1:
    import math


def main() -> None:
    print(math.floor(2.5))


if __name__ == "__main__":
    main()
