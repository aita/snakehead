# error: 8:11: str() of a Loud | None whose class defines __str__ is not supported yet: test `is not None` first
class Loud(Exception):
    def __str__(self) -> str:
        return "loud"


def show(e: Loud | None) -> None:
    print(e)


show(None)
