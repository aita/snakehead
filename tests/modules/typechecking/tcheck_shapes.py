"""A module a's annotations name, imported there only for types."""
print("shapes top")


class Shape:
    def __init__(self, sides: int) -> None:
        self.sides = sides

    def label(self) -> str:
        return str(self.sides) + " sides"
