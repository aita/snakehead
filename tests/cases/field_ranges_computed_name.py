# snakehead: mode=python
# A name that is known only when the program runs may be any field's: none is a machine integer (Semantic.Field_ranges).


class Box:
    def __init__(self):
        self.plain = 1
        self.other = 2

    def turn(self):
        self.plain = (self.plain * 31 + 7) & 65535
        return self.plain + self.other


b = Box()
print(b.turn())
for n in ("plain", "other"):
    setattr(b, n, 2**70 + len(n))
print(b.plain, b.other, b.turn(), b.turn())
