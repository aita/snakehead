# differs: typed
# a float without a warning, where CPython gives a value of the type of the data
import statistics
def f(xs):
    m = statistics.mean(xs)
    return m * 2
print(f([1, 2, 3]))
