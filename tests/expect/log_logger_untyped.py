# expect: TypeError: snakehead.log: a call that logs is made where the program is compiled
# snakehead: mode=python
"""A Logger held where its type is not known: the call cannot be made as the program is compiled, and says so."""
from snakehead import log

x = log.bind(a=1)
x.info("m")
