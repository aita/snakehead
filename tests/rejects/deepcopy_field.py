# error: 15:5: copy.deepcopy() of a A: its field 'd' of type dict[str, int] is not copied by dynamic code yet
import copy


class A:
    def __init__(self) -> None:
        self.d: dict[str, int] = {"a": 1}


class B:
    def __init__(self) -> None:
        self.a = A()


b = copy.deepcopy(B())
print(b.a.d)
