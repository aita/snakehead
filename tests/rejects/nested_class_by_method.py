# error: 9:5: run overrides A.run, a class defined inside the class, with a method: not supported
class A:
    class run:
        pass


class B(A):

    def run(self) -> str:
        return "B.run"


print(B().run())
