# error: 5:7: Random has no attribute _index
import random

r = random.Random(1)
print("{0._index}".format(r))
