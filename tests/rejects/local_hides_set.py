# error: 3:19: local variable set is used before it is assigned
def main() -> None:
    s: set[int] = set()
    print(len(s))
    set = 3
    print(set)


if __name__ == "__main__":
    main()
