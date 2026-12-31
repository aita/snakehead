# differs: typed dynamic
# ... that held an int first: an error
class Box[T]:
    def __init__(self, v: T): self.v = v
    def put(self, v: T): self.v = v
b = Box(1)
b.put(1.5)
print(b.v)
b.put(True)
print(b.v)
