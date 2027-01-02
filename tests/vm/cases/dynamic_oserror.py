# snakehead: mode=python
"""args, and an OSError's errno, strerror and filename, read of an exception in an untyped name."""


class Mine(OSError):
    def __init__(self, path):
        super().__init__(5, "mine", path)
        self.path = path


class Own(OSError):
    def __init__(self, n):
        super().__init__("own")
        self.errno = n


def f(e):
    print(
        e.errno,
        e.strerror,
        e.filename,
        hasattr(e, "errno"),
        getattr(e, "strerror", 0),
    )


for e in [OSError(), OSError("x"), OSError(2, "No")]:
    print(e.args)
for e in [
    OSError(),
    OSError("x"),
    OSError(2, "No"),
    OSError(2, "No", "file"),
    FileNotFoundError(2, "No"),
    TimeoutError(1, "t", None),
]:
    f(e)
f(Mine("p"))
print(Mine("p").path)
print(Own(7).errno, Own(7).args)
try:
    raise PermissionError(13, "denied", "secret")
except OSError as e:
    f(e)
v = ValueError("a", 1)
print(v.args, hasattr(v, "errno"), getattr(v, "errno", "none"))
