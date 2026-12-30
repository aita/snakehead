# error: 5:14: the class C, defined in a function, computes a value in its body: not supported yet (define it in the module)
# snakehead: dynamic
def f():
    class C:
        xs = []

    C.xs.append(1)
    return C.xs


print(f(), f())
