# error: 6:5: the class C, defined in a function, reads handler, a variable of the function: not supported yet (define it in the module)
# snakehead: mode=python
def f():
    from math import floor as handler

    class C:
        def g(self):
            return handler(3.5)

    return C().g()


def handler(x):
    return "the module's", x


print(f())
