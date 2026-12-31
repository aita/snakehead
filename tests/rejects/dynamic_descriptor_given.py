# error: 6:1: a descriptor that a class is given after its class statement is not supported yet
# snakehead: dynamic
class T:
    def __get__(self, o, c=None): return 1
class D: pass
D.y = T()
