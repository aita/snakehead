"""except ... as e may reuse a parameter's name: CPython rebinds it in the handler and unbinds it
after."""


def parse(e: str) -> int:
    try:
        return int(e)
    except ValueError as e:
        print("bad", str(e))
        return 0


def main() -> None:
    print(parse("3"), parse("x"))


main()
