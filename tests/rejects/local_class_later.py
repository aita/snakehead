# error: 4:5: the class C, defined in a function, reads D, a variable of the function: not supported yet (define it in the module)
# snakehead: dynamic
def f():
    class C:
        def other(self):
            return D()

    class D:
        pass

    return C().other()


print(type(f()).__name__)
