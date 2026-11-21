"""A fault comes after the effects Python performs before it: `say(1)` is
printed, then reading ys[5] faults (IndexError)."""


def say(v: int) -> int:
    print("say", v)
    return v


def main() -> None:
    ys = [1, 2]
    print(say(1) + ys[5])


if __name__ == "__main__":
    main()
