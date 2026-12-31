# differs: typed dynamic
# def f(n: int = None)
def f(n: int = None):
    return n
print(f(), f(2))
