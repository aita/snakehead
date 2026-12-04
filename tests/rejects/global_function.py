# error: 6:5: global helper: helper is a function, class or import of the module, not a variable
def helper() -> None:
    pass

def f() -> None:
    global helper
