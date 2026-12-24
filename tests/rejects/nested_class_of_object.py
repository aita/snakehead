# error: 8:7: B is a class defined inside A, which is read from an object only as self.B in a method yet: write A.B
class A:
    class B:
        pass


a = A()
print(a.B)
