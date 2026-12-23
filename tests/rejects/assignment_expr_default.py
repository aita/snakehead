# error: 2:17: an assignment expression (:=) in a default value is not supported yet: assign the name in a statement before it
def f(a: int = (x := 1)) -> int:
    return a
