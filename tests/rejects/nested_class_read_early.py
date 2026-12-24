# error: 7:9: B is read before the class B is defined in the body of A: not supported (rename one)
class B:
    v = 1


class A:
    y = B.v

    class B:
        v = 2


print(A.y)
