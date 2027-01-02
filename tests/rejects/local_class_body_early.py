# error: 7:13: the class C, defined in a function, computes a value in its body: not supported yet (define it in the module)
# snakehead: mode=python
"""CPython reads the module's n in the body, not the function's, since the body binds n."""
n = "module"
def f(n):
    class C:
        n = n

    return C.n


print(f(1))
