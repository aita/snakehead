# error: 6:11: can only assign array (not "list[int]") to array slice

from array import array

xs = array("i", [1, 2])
xs[0:1] = [3]
print(xs)
