# snakehead: mode=python
class K:
    def __init__(self):
        self.kept = None

    def walk(self):
        for x in [7, 8, 9, 10]:
            yield x

    def keeper(self):
        g = self.walk()
        self.kept = g
        return g


def ident(x):
    return x


k = ident(K())
for x in k.keeper():
    if x == 8:
        break
print(list(k.kept))
k = ident(K())
print(any(x == 8 for x in k.keeper()), list(k.kept))
k = ident(K())
for x in map(str, k.keeper()):
    if x == "8":
        break
print(list(k.kept))
k = ident(K())
for i, x in enumerate(k.keeper()):
    if i == 1:
        break
print(list(k.kept))
k = ident(K())
for x, y in zip(k.keeper(), [1, 2]):
    pass
print(list(k.kept))
