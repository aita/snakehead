# error: 8:16: B here is a class that D, a subclass, has another of: which one an object has is decided when the program runs, which is not supported yet (write A.B, or a method that subclasses override)
class A:
    class B:
        def n(self) -> int:
            return 1

    def make(self) -> int:
        return self.B().n()


class D(A):
    class B(A.B):
        def n(self) -> int:
            return 2


print(D().make())
