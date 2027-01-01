# snakehead: mode=python
# A module with the marker whose types are all known: the mean of ints is an int where it is one, as CPython's.
import statistics
from statistics import median

print(statistics.mean([1, 2, 3]), median([3, 1.5, 2]), statistics.variance([1, 2, 3]), statistics.fmean([1, 2, 3]))
f = statistics.mean
print(f([2, 4]))
