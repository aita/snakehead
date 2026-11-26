# error: 7:12: a type object's __doc__ is not supported
class A:
    pass


def f(a: A) -> str:
    return type(a).__doc__
