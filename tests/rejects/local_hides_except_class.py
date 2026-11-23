# error: 13:12: local variable E is used before it is assigned
class E(Exception):
    pass


def f() -> None:
    raise E


def main() -> None:
    try:
        f()
    except E:
        print(1)
    E = 3
    print(E)


if __name__ == "__main__":
    main()
