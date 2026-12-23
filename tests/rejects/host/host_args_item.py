# error: 6:14: expected str, got int
from controls import Controls


def main(c: Controls) -> None:
    c.button(1)
