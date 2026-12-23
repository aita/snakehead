# error: 12:9: super().__exit__() outside an __exit__ is not supported yet
class A:
    def __enter__(self) -> None:
        pass

    def __exit__(self, a: object, b: object, c: object) -> None:
        print(a is None)


class B(A):
    def leave(self) -> None:
        super().__exit__(None, None, None)


with B():
    pass
