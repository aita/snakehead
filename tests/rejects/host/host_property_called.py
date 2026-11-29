# error: 6:11: area is a property: read it without calling it
from shapes import Point


def main(p: Point) -> None:
    print(p.area())
