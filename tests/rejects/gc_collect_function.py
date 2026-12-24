# error: 4:5: gc.collect() can only be a statement of its own: the number CPython returns is of the objects its reference counts left over, which Snakehead does not have
from gc import collect

f = collect
