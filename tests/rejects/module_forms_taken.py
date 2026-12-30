# error: 10:5: enum.Enum: the module has another Enum here, and what is read of the module enum is imported by its own name; not supported yet (give the other Enum another name)
import enum


class Enum:
    pass


class Color(
    enum.Enum,
):
    RED = 1


print(Color.RED, Enum() is None)
