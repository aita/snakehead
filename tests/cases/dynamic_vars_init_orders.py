# snakehead: mode=python
# vars() of objects whose __init__ sets a field before that of the class above on one path, and after it on another.
class Point:
    def __init__(self, x):
        self.x = x
        self.label = "p"
        self.y = 0


class Twice(Point):
    def __init__(self, k):
        self.k = k
        if k == 0:
            self.y = 0
            super().__init__(5)
        else:
            super().__init__(6)
            self.y = 1


print(list(vars(Twice(0))), list(vars(Twice(1))))
class Other(Point):
    def __init__(self, k):
        self.k = k
        if k > 1:
            self.y = 5
            super().__init__(k)
        else:
            super().__init__(k)


print(list(vars(Other(1))), list(vars(Other(2))))
