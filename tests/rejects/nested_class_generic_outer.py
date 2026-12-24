# error: 3:5: a class defined inside a generic class is not supported yet: define it in the module
class A[T]:
    class B:
        pass


print(A.B)
