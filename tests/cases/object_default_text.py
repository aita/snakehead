# The text of an object whose class has none: object's, or the one of a class below it.
import dataclasses


class Value:
    def show(self) -> str:
        return str(self)

    def both(self) -> tuple[str, str]:
        return f"{self}", repr(self)


class Number(Value):
    def __init__(self, s: str) -> None:
        self.s = s

    def __str__(self) -> str:
        return self.s


class Named(Value):
    def __repr__(self) -> str:
        return "Named"


class V:
    pass


@dataclasses.dataclass
class D:
    a: V
    b: int = 1


print(Number("7").show(), Named().show(), Number("8").both()[0], Number("8").both()[1][:27], Named().both())
print(Value().show()[:26], repr([V()])[:23], str(D(V()))[:26], str({1: V()})[:26], len(str(V())) > 24)
v = V()
print(str(v) == repr(v) == f"{v}", str(v) == str(V()))
