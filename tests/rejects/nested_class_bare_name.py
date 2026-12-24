# error: 7:15: unknown function B
class A:
    class B:
        pass

    def f(self) -> None:
        print(B())


A().f()
