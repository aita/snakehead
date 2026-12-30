# error: 9:12: at may be used before it is assigned
def index(xs: list[int], u: int) -> int:
    for i in range(len(xs)):
        if u < xs[i]:
            break
        at = i
    else:
        at = len(xs)
    return at


def main() -> None:
    print(index([1, 3, 5], 4))


if __name__ == "__main__":
    main()
