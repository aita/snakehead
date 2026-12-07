"""`from m import x` the order of initialisation shows always fails (D1): warned of when
compiling, CPython's ImportError when the program runs."""
import ioimp.a

print(ioimp.a.LIMIT)
