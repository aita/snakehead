# error: 2:6: TypeAlias needs `from typing import TypeAlias`
Vec: TypeAlias = tuple[float, float]


def main() -> None:
    v: Vec = (1.0, 2.0)
    print(v)
