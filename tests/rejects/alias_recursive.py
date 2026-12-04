# error: 2:13: the alias Tree names itself: a recursive type alias is not supported
Tree = list["Tree"]


def main() -> None:
    t: Tree = []
    print(len(t))


if __name__ == "__main__":
    main()
