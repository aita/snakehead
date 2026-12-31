# differs: typed
# best = float('inf'), then ints: floats, with a warning
best = float("inf")
for x in [3, 1, 2]:
    if x < best:
        best = x
print(best)
