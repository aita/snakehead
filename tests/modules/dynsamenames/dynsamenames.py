# snakehead: mode=python
# Attributes of a class below one of the same name in another module.
import dynsamenames_lib as lib
class C(lib.C):
    y = 1
    x = 9
    def g(self): return self.x, lib.C.x
class D(lib.C):
    def g(self): return self.x
print(C().g(), D().g(), lib.C().x, D.x, C.x)
