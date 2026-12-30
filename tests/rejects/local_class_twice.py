# error: 4:5: C names the class defined here and something else in f: not supported (rename one)
# snakehead: dynamic
def f(x):
    class C:
        pass

    if x:
        C = int
    return C


print(f(1))
