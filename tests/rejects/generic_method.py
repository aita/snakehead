# error: 8:5: a generic method cannot be overridden yet
class A:
    def m[T](self, x: T) -> T:
        return x


class B(A):
    def m[T](self, x: T) -> T:
        return x
