"""Class attributes another module assigns."""


class Reg:
    count = 0
    names = ["a"]
    limit: int | None = 5

    def bump(self) -> int:
        Reg.count += 1
        return self.count


class Low(Reg):
    count = 50


def total() -> int:
    return Reg.count + Low.count
