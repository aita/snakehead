# error: 5:5: a class below dict with an __iter__ of its own is not supported yet
# snakehead: mode=python
class D(dict):
    x = 1
    def __iter__(self):
        return iter(())


print(D())
