# snakehead: mode=python
# A bool as an index is the int it is.
print("ab"[True], [1, 2][1 > 0], (3, 4)["x" == "y"], b"ab"[True])
def f(c): return "no yes".split()[c], ".#"[c], ("f", "t")[c]
print(f(True), f(1 == 2))
xs = [5, 6]; xs[3 > 2] = 9; print(xs); del xs[False]; print(xs)
print([10, 20, 30][True + True], "%s" % (["x", "y"][len(xs) > 0],))
