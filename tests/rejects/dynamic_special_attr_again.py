# error: 18:1: A.__len__, a special method given as a class attribute, set again is not supported yet
# snakehead: mode=python
def make():
    return lambda self: 1


one = make()


class A:
    __len__ = one


print(len(A()))


# (what len() calls is not the attribute's variable)
A.__len__ = lambda self: 2
print(len(A()))
