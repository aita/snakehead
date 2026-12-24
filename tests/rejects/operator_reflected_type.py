# error: 7:7: expected int, got str
class B:
    def __rmul__(self, other: int) -> str:
        return "B"


print("a" * B())
