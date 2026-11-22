# error: 3:5: generic methods are not supported yet
class A:
    def m[T](self, x: T) -> T:
        return x
