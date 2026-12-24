# error: 6:23: expected list[str] | str, got None
from controls import Controls


def main(c: Controls) -> None:
    c.button("a", pad=None)
