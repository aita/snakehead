# error: 12:1: assigning __class__ is not supported
# snakehead: mode=python
class A:
    pass


class B:
    pass


a = A()
a.__class__ = B
