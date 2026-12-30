# error: 12:9: the field run of Q has the name of a method of its base class P (line 5): not supported yet, give one of them another name
# CPython: the field hides the method for that object, for the base's code too
class P:
    # (its own go() calls run)
    def run(self) -> int:
        return 1


class Q(P):
    def __init__(self) -> None:
        super().__init__()
        self.run = 5


print(Q().run)
