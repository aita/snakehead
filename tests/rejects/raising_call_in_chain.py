# error: 14:19: a later operand of a comparison chain that needs statements before it (a raising call
class Oops(Exception):
    pass


def middle(n: int) -> int:
    if n < 0:
        raise Oops()
    return n


def main() -> None:
    try:
        print(1 < middle(2) < 3)
    except Oops:
        print("oops")


if __name__ == "__main__":
    main()
