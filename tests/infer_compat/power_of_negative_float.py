# differs: typed dynamic
# a nan where CPython gives a complex, with a warning
def root(x, n):
    return x ** (1 / n)
print(root(8, 3), root(-8, 3))
