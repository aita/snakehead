# snakehead: mode=python
def t(x):
    class M(Exception): pass
    y = M(x)
    print(x + 2j, (-8.0) ** x)
t(0.5)
