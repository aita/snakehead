# error: 15:12: returning getattr()'s result directly: mypy --strict reads it as Any (warn_return_any)
class Shape:
    pass


class Circle(Shape):
    def __init__(self, r: float) -> None:
        self.r = r


def diameter(s: Shape) -> float:
    if not isinstance(s, Circle):
        return 0.0
    # snakehead knows s.r is a float; mypy's getattr gives Any, which --strict will not return
    return getattr(s, "r") * 2


def main() -> None:
    print(diameter(Circle(1.5)))


if __name__ == "__main__":
    main()
