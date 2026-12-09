"""A constrained generic function with a default argument: its explicit specialisations
repeat no default (C++ rejects a redefinition), and a call without the argument gets it."""


def scale[T: (int, float)](xs: list[T], k: int = 2) -> list[T]:
    return [x * k for x in xs]


def shift[T: (int, float)](x: T, by: T, scale: int = 1, label: str = "s") -> T:
    return (x + by) * scale


def main() -> None:
    print(scale([1, 2, 3]), scale([1.5], 3), scale([4], k=0))
    print(shift(1, 2), shift(1.5, 2.0, 2), shift(2, 3, label="t"))


if __name__ == "__main__":
    main()
