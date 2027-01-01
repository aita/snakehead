# error: 3:5: a class defined inside a generic class, which reads its type parameter, is not supported yet: define it in the module
class A[T]:
    class B:
        def get(self, x: T) -> T:
            return x


print(A.B)
