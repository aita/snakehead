# differs: typed dynamic
# a class with a type parameter that held a float first: a later int loses digits
class Box[T]:
    def __init__(self): self.items: list[T] = []
    def put(self, v: T): self.items.append(v)
b = Box()
b.put(1.5); b.put(9007199254740993)
print(b.items)
