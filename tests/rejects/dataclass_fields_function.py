# error: 12:15: dataclasses.fields() is not supported
from dataclasses import dataclass, fields


@dataclass
class P:
    x: int


def main() -> None:
    p = P(1)
    print(len(fields(p)))
