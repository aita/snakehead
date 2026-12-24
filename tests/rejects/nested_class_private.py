# error: 3:5: a class defined inside a class with a private name (__B) is not supported yet: name it _B
class A:
    class __B:
        pass

    def f(self) -> None:
        print(self.__B)
