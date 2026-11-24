# error: 20:13: list[int] | None has no method append
class Oops(Exception):
    pass


def step() -> None:
    raise Oops()


class Box:
    def __init__(self) -> None:
        self.kids: list[int] | None = None

    def fill(self) -> None:
        try:
            step()
            self.kids = []
        except Oops:
            # the handler may start before the assignment
            self.kids.append(1)
