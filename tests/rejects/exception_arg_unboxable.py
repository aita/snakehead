# error: 4:22: list[int] where Any is expected: only a list[Any] can be stored as Any (isinstance(x, list) narrows to list[Any]): build the list as a list[Any]
def main() -> None:
    xs: list[int] = [1, 2]
    raise ValueError(xs)


main()
