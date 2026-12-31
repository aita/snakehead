# differs: typed
# a float without a warning, where CPython gives a value of the type of the data
import statistics
xs = [1, 2, 3]
m = statistics.mean(xs)
print(m)
