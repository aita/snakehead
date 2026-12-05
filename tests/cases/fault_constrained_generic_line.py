# A fault in a constrained generic function, one explicit specialization per type (`template <>
# inline`), is reported at its line under MSVC's dev build too, not at its call (item 2).


def scaled[T: (int, float)](x: T, limit: int) -> T:
    if limit < 0:
        raise ValueError("negative")
    return x * limit


def main() -> None:
    print(scaled(2, 3), scaled(1.5, 2))
    print(scaled(2.5, -1))


if __name__ == "__main__":
    main()
