# error: 6:15: expected Tag | None, got Point
from shapes import Labeled, Point


def main(p: Labeled) -> None:
    p.label = Point()
