# error: 4:5: U is bound only when its class statement ends: CPython raises NameError here (set U.one after the class)
# snakehead: mode=python
class U:
    one = U()


print(U.one)
