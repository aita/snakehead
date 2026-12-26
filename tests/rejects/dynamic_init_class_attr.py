# error: 8:5: __init__ given as a class attribute is not supported yet: write a def
# snakehead: dynamic
def start(self):
    self.n = 1


class A:
    __init__ = start


print(A().n)
