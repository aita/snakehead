# error: 6:23: expected list[str] | str, got tuple[str, str]
from controls import Controls


def main(c: Controls) -> None:
    c.button("a", pad=("b", "c"))
