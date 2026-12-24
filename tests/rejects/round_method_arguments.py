# error: 7:7: A.__round__ does not take the 1 argument(s) this call gives it
class A:
    def __round__(self) -> int:
        return 1


print(round(A(), 2))
