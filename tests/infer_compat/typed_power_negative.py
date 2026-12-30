# differs: typed
# int ** a negative int that is no constant: ValueError, without a warning
xs = [2, -1]
print([3 ** x for x in xs], 2 ** xs[1])
