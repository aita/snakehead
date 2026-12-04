# error: 3:1: module variable count has no value
# a bare annotation binds nothing: a read would be CPython's NameError
count: int


def main() -> None:
    print(count)


if __name__ == "__main__":
    main()
