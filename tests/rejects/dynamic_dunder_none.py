# error: 9:5: __iadd__ = None in a class
# snakehead: mode=python
class A:
    def __iadd__(self, x):
        return self


class B(A):
    __iadd__ = None


b = B()
b += 1
