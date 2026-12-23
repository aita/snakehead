# error: 6:8: a Node as a condition is not supported yet: Group, a class below Node, defines __len__
from handmade_below import Node


def main(n: Node) -> None:
    if n:
        print(1)
