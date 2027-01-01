# differs: typed dynamic
# a class in a function that reads its variable: an error
def mk(k):
    class C:
        def __init__(self): self.k = k
    return C
a, b = mk(1)(), mk("x")()
print(a.k, b.k, isinstance(a, type(b)))
