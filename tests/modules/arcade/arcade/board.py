"""A board of cells; its size comes from the package."""
from . import SIZE


class Board:
    def __init__(self) -> None:
        self.cells: list[int] = []
        for _ in range(SIZE * SIZE):
            self.cells.append(0)

    def put(self, row: int, col: int, value: int) -> None:
        self.cells[row * SIZE + col] = value

    def get(self, row: int, col: int) -> int:
        return self.cells[row * SIZE + col]

    def score(self) -> int:
        return sum(self.cells)
