# error: 15:1: A.__len__, a special method given as a class attribute, set again is not supported yet
# snakehead: dynamic
def one(self):
    return 1


class A:
    __len__ = one


print(len(A()))


# (what len() calls is not the attribute's variable)
A.__len__ = lambda self: 2
print(len(A()))
