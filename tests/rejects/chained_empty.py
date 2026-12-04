# error: 3:13: one empty container for several targets
def f() -> int:
    a = b = []
    a.append(1)
    return len(b)


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
