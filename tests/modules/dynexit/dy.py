# snakehead: mode=python
class Base:
    def __init__(self, r):
        self.r = r
    def __enter__(self):
        return self
    def __exit__(self, t, v, tb):
        print("base", v)
        return self.r
