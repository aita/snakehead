# snakehead: mode=python
# expect: x, a descriptor of the class 'Typed', given to a class this way is not supported by Snakehead yet
# A descriptor that the class's body takes out of a dict: known for none, and refused where the class is made


class Typed:
    def __get__(self, obj: object, cls: type | None = None) -> int:
        return 1


table = {"typed": Typed()}


class C:
    x = table["typed"]


print("not here")
