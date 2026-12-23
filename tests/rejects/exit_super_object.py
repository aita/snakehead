# error: 12:29: super().__exit__() giving an object to b, hinted object, is not supported yet
class A:
    def __enter__(self) -> None:
        pass

    def __exit__(self, a: object, b: object, c: object) -> None:
        print(a is None)


class B(A):
    def __exit__(self, a: object, b: object, c: object) -> None:
        super().__exit__(a, "text", c)


with B():
    pass
