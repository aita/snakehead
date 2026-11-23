# error: 13:15: a call that can raise and returns nothing must be a statement
class Oops(Exception):
    pass


def check(n: int) -> None:
    if n < 0:
        raise Oops()


def main() -> None:
    try:
        print(check(1))
    except Oops:
        print("oops")


if __name__ == "__main__":
    main()
