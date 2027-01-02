# snakehead: mode=python
# ... and by its own name.
from dyntextnames_lib import id

class K: pass
s = str(K()); print(s.startswith("<__main__.K object at 0x"), id)
