# snakehead: mode=python
# A name that a class body binds more than once, read through the class and its objects.
class Shop:
    rate = 2
    rate = rate + 1
    kind = 1
    kind = "two"
    size = 1
    size = size + 0.5
    mode = None
    mode = "big" if rate > 2 else mode
    a = 1
    a = [a, a]
    d = a
    take = len
    take = lambda self, n: [self.rate, n]

    def total(self, n):
        return self.rate * n

    def what(self):
        return self.kind, self.size, self.mode, self.a, self.d, self.take(1)


class Sub(Shop):
    rate = 1.5
    rate = "s"


def of(x):
    r = x.rate
    return r


s = Shop()
print(s.total(3), s.what(), of(s), of(Sub()), Shop.rate, Shop.kind)
k = Shop.kind
r = Sub.rate
z = s.size
print(k, r, z)
s.rate = [0]
Shop.kind = None
print(of(s), of(Shop()), Shop.kind, Sub().what())
