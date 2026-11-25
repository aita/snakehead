# error: 6:9: field() is supported only as the default of a dataclass field
from dataclasses import field


def main() -> None:
    x = field(default=1)
