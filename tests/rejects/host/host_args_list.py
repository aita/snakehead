# error: 6:14: expected str, got list[str]
from controls import Controls


def main(c: Controls, xs: list[str]) -> None:
    c.button(xs)
