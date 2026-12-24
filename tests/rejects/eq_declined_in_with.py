# error: 15:9: a NotImplemented returned inside a with statement is not supported yet: its __exit__ runs before the comparison sees it (return it after the with)
class Quiet:
    def __enter__(self) -> None:
        pass

    def __exit__(self, kind: object, value: object, tb: object) -> None:
        pass


class Draft:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        with Quiet():
            if not isinstance(other, Draft) or self.n == 0:
                return NotImplemented
        return self.n == other.n


a = Draft(0)
print(a == a)
