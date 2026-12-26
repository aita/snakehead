# error: 7:5: __get__ is not supported
class Ten:
    """What an attribute that is one gives is its __get__'s value, which compiled code would not call."""

    value: int = 10

    def __get__(self, obj: object, owner: object = None) -> int:
        return self.value


def main() -> None:
    print(Ten().value)
