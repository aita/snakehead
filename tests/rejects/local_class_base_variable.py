# error: 4:5: the class C, defined in a function, reads base, a variable of the function: not supported yet (define it in the module)
# snakehead: mode=python
def f(base):
    class C(base):
        pass

    return C


print(f(ValueError).__name__)
