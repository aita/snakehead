# error: 17:9: Logger.update overrides Node.update, which is claimed @noalloc (line 10), but this appends to a list, which can allocate
from snakehead.pragma import noalloc


class Node:
    def __init__(self) -> None:
        self.ticks = 0
        self.log: list[int] = []

    @noalloc
    def update(self) -> None:
        self.ticks = 1


class Logger(Node):
    def update(self) -> None:
        self.log.append(self.ticks)
