# error: 5:5: passes deep an ever larger type


def main() -> None:
    def deep(x, n):
        return 0 if n == 0 else deep((x, x), n - 1)

    print(deep(1, 3))


main()
