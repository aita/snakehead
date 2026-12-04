# error: 4:5: an import inside an if, loop, try or with is not supported
# a standard module inside a try at the top
try:
    import math
except ImportError:
    pass


def main() -> None:
    print(math.floor(2.5))


if __name__ == "__main__":
    main()
