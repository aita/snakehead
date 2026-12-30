# error: 9:5: B.run, a class defined inside the class, overrides the method A.run: not supported
class A:
    def run(self) -> str:
        return "A.run"


class B(A):

    class run:
        pass


print(B().run())
