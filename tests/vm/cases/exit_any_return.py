# snakehead: mode=python
class Q:
    def __enter__(self):
        return self

    def __exit__(self, t, v, tb):
        return False


class W:
    def __init__(self, r):
        self.r = r

    def __enter__(self):
        return self

    def __exit__(self, t, v, tb):
        return self.r


def f():
    with Q():
        return 5


def g(r):
    with W(r):
        return 6


def h(r):
    with W(r):
        raise ValueError("lost")


def k(r):
    with W(r):
        x = 1
        raise ValueError("lost")
        return x


print(f(), g(0), g(1), k(1))
h(1)
try:
    h(0)
except ValueError as e:
    print("raised", e)
