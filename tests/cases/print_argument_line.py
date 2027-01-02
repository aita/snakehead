# snakehead: mode=python
# an argument of a print() over several lines raises: the traceback names its own line
class R:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        return f"R{self.n}"


def bad(n):
    if n == 2:
        raise ValueError("two")
    return R(n)


print(
    bad(0),
    bad(1),
    bad(2),
)
