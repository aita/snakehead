# snakehead: mode=python
# An __init_subclass__ of a class that a module between gives on, by a star import and by another name.
import dynhookexports_mid as nm, dynhookexports_mid
from dynhookexports_mid import Middle, Plug as Pl
class A(Middle, tag="a"): pass
class B(nm.Plug): pass
class C(dynhookexports_mid.Middle, tag="c"): pass
class Plug(Pl, tag="own"):
    def __init_subclass__(cls, other=0): Pl.seen.append(("mine", other)); super().__init_subclass__(tag=str(other))
class E(Plug, other=4): pass
class F(E): pass
print(Pl.seen)
