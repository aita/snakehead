# error: 5:21: the class C, defined in a function, computes a value in its body: not supported yet (define it in the module)
# snakehead: mode=python
def f(n):
    class C:
        __slots__ = ("a", n)

    return C.__slots__


print(f("b"))
