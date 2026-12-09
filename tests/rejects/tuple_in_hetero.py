# error: 6:16: `in` on a tuple[int, str] is not supported yet


def main() -> None:
    t = (1, "a")
    print(1 in t)


if __name__ == "__main__":
    main()
