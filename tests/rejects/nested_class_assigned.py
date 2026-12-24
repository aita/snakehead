# error: 7:1: A.B = ...: A.B is a class defined inside a class, which cannot be given another value yet
class A:
    class B:
        pass


A.B = int
