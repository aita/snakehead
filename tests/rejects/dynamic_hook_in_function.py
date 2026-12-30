# error: 6:5: class A, defined in a function, below a class whose __init_subclass__ gives it an attribute is not supported yet (define it in the module)
# snakehead: dynamic
class P:
    def __init_subclass__(cls, tag=0): cls.tag = tag
def f(i):
    class A(P, tag=i): pass
    return A
print(f(1).tag, f(2).tag)
