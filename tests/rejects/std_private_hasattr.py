# error: 5:7: Random has no attribute _index, nor does any class derived from it
import random

r = random.Random(1)
print(hasattr(r, "_index"))
