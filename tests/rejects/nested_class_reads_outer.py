# error: 6:13: A is bound only when its class statement ends: CPython raises NameError here (read it in a method's body)
class A:
    y = 1

    class B:
        x = A.y


print(A.B.x)
