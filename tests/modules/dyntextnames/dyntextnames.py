# snakehead: mode=python
# An object's default text where id, type and hex are imported.
from dyntextnames_lib import *
class K: pass
s = str(K()); print(s.startswith("<__main__.K object at 0x"), id, hex(1), type)
