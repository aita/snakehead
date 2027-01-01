# differs: typed dynamic
# an int given to a float hint, with a warning
def f(x: float):
    return x // 2, x % 2, f"{x}"
print(f(7))
