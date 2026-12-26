def squares(n: int) -> list[int]:
    return [i * i for i in range(n)]


def main() -> None:
    print(sum(squares(10)))


if __name__ == "__main__":
    main()
