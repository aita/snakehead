# snakehead: mode=python
# A class with the name of one of another module that has an __init_subclass__.
import dynhooknames_lib
from dynhooknames_lib import Plug as P2
class Plug: pass
class C(Plug): pass
class D(dynhooknames_lib.Plug, a=1): pass
class E(P2, b=2): pass
class F(dynhooknames_lib.Two, c=3): pass
print(dynhooknames_lib.Plug.seen, C().__class__.__name__)
