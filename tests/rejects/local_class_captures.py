# error: 3:5: the class C, defined in a function, reads n, a variable of the function: not supported yet (define it in the module)
def f(n: int) -> int:
    class C:
        def get(self) -> int:
            return n

    return C().get()


print(f(1))
