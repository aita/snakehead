# SPDX-License-Identifier: MIT
# snakehead: mode=python
# a != b: each side's __ne__, or its __eq__ where it has none
log = []
class Base:
    def __eq__(self, o): log.append("B.eq"); return NotImplemented
class Derived(Base):
    def __ne__(self, o): log.append("D.ne"); return NotImplemented
class Other:
    def __eq__(self, o): log.append("O.eq"); return NotImplemented
print(Base() != Other(), log); log.clear()
print(Base() != Base(), log); log.clear()
print(Derived() != Derived(), log); log.clear()
print(Derived() != Other(), log); log.clear()
print(Other() != Derived(), log); log.clear()
print(Derived() != Base(), log); log.clear()
print(Base() != Derived(), log); log.clear()
from dataclasses import dataclass
@dataclass
class DC:
    x: int = 1
class NN:
    def __ne__(self, o): log.append("N.ne"); return True
class Plain: pass
print(DC() != DC(), DC() != DC(2), DC() != 3, log)
print(Plain() != NN(), NN() != Plain(), Plain() != Plain(), log); log.clear()
print(DC() != NN(), log); log.clear()
print(1 != NN(), None != NN(), NN() != None, log); log.clear()
print([Base()] != [Derived()], (Base(),) != (Derived(),), log); log.clear()
def f(a, b): return a != b
for a, b in [(Base(), Derived()), (Derived(), Base()), (Plain(), NN()), (NN(), 1), (1, NN()), (Other(), Derived())]:
    print(f(a, b), log); log.clear()
