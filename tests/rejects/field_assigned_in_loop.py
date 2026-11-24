# error: 9:13: list[int] | None has no method append
class Box:
    def __init__(self) -> None:
        self.kids: list[int] | None = None

    def fill(self) -> None:
        # the assignment narrows the field on to the loop's end, not over the back edge
        for i in range(3):
            self.kids.append(i)
            self.kids = []
