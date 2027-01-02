# snakehead: mode=python
# Classes whose methods have a decorator, for dyndecorated.py.
def log(f):
    def w(*a, **k):
        return ("lib", f(*a, **k))
    return w
class C:
    x = 5
    @log
    def go(self, n=1): return "lib.go", n
    def area(self): return 0
    def show(self): return self.area()
class Alone:
    @log
    def go(self): return "alone"
