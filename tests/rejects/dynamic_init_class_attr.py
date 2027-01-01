# error: 11:5: __init__ given as a class attribute is not supported yet: write a def
# snakehead: mode=python
def make():
    return lambda self: None


start = make()


class A:
    __init__ = start


print(A().n)
