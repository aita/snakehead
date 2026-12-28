# error: 7:5: class A, defined in a function, below a class with an __init_subclass__ is not supported yet (define it in the module)
# snakehead: dynamic
class P:
    n = 0
    def __init_subclass__(cls, tag=0): P.n += 1
def f():
    class A(P): pass
    return A
f(); f()
print(P.n)
