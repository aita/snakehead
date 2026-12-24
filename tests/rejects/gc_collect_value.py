# error: 5:7: gc.collect() can only be a statement of its own: the number CPython returns is of the objects its reference counts left over, which Snakehead does not have
import gc

gc.collect()
print(gc.collect())
