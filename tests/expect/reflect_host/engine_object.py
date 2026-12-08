# expect: AttributeError: 'Leaf' object has no attribute 'extra'
# expect-line: 25
"""SPEC.md 4.3 row 14: a script class deriving from a host (engine) class is not closed:
CPython's binding may give its objects attributes no table lists, so an absent name raises
AttributeError rather than answer False. The script class's own fields are answered from its
table."""
from tree import TreeNode


class Leaf(TreeNode):
    def __init__(self, name: str) -> None:
        super().__init__()
        self.name = name

    def weight(self) -> float:
        return 1.0

    def show(self) -> None:
        print(self.name)


def main() -> None:
    leaf = Leaf("a")
    for n in ["name", "extra"]:
        print(n, hasattr(leaf, n))


if __name__ == "__main__":
    main()
