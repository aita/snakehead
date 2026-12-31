# differs: typed dynamic
# a bool given to an int hint: an error
def f(x: int | str):
    return x
print(f(True))
