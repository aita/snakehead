"""An import cycle at the modules' tops: shapes_a imports shapes_b, which imports
shapes_a back. Each read runs once the name it reads is bound, as CPython runs the tops: the
order of the prints is CPython's order of initialisation."""
import shapes_a


def main() -> None:
    print(shapes_a.describe(shapes_a.make_square(3)))
    print(shapes_a.describe(shapes_a.make_square(2)))
    print(shapes_a.total_area())


if __name__ == "__main__":
    main()
