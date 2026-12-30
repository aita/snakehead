# error: 4:5: the class C, defined in a function, has an attribute of its own stored: not supported yet (define it in the module)
# snakehead: dynamic
def f():
    class C:
        n = 0

    C.n += 1
    return C.n


print(f(), f())
