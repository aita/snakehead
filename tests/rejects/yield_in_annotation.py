# error: 2:11: yield expression cannot be used within an annotation
def f(a: (yield)) -> None:
    pass
