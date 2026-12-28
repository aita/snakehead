# error: 12:1: U.names = ... would give U an attribute of its own (names is bound in a base class)
# snakehead: dynamic
class T:
    names = "t"


class U(T):
    pass


# (CPython keeps T.names as it is)
U.names = "u"
print(T.names, U.names)
