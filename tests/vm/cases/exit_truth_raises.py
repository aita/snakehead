# snakehead: mode=python
class T:
    def __bool__(self):
        raise KeyError("b")


class W:
    def __enter__(self):
        return 1

    def __exit__(self, t, v, tb):
        return T()


try:
    with W():
        raise ValueError("v")
except KeyError as e:
    print(repr(e), repr(e.__context__))
