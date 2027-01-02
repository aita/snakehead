# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A mixin by a value: what only a class below it has is an AttributeError of an object of its own."""
class Named:
    def name(self): return type(self).__name__
class Loud:
    def shout(self): return self.name().upper() + self.mark
class Dog(Loud, Named): mark = "!"
kinds = [Loud, Named, Dog]
print([isinstance(Dog(), k) for k in kinds], Dog().shout())
for k in kinds:
    try: print(k().shout())
    except AttributeError as e: print(e)
print(kinds[0].shout(Dog()))
