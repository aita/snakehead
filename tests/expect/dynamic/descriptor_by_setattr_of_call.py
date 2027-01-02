# snakehead: mode=python
# expect: x, a descriptor of the class 'Typed', given to a class this way is not supported by Snakehead yet
# A class that a call gives, which has the name already: the store would be of a plain value
class Typed:
    def __get__(self, obj: object, owner: type | None = None) -> str:
        return "got"


class A:
    x = 1


def pick() -> type:
    return A


setattr(pick(), "x".lower(), Typed())
print("not here")
