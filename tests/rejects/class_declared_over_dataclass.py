# error: 10:1: kind is a constant of the class Num, and Node declares it as a field, which has no value of a class yet: not supported (give it a value there, or leave the declaration out)
from dataclasses import dataclass


class Node:
    kind: str


@dataclass
class Num(Node):
    v: int
    kind = "num"


def kind(n: Node) -> str:
    return n.kind


print(kind(Num(1)))
