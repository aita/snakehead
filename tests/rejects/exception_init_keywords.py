# error: 4:9: BaseException.__init__() takes no keyword arguments (CPython raises TypeError)
class Named(Exception):
    def __init__(self, what: str) -> None:
        super().__init__(what=what)


raise Named("x")
