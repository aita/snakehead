# differs: typed dynamic
# del a.x: an error
class A:
    def __init__(self): self.x = 1
a = A()
del a.x
print(hasattr(a, "x"))
