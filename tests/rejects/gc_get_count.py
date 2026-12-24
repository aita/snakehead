# error: 4:7: gc.get_count is not supported: there are no generations; snakehead.heap_info() has the heap's figures
import gc

print(gc.get_count())
