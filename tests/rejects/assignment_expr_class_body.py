# error: 3:15: an assignment expression (:=) in a class body is not supported yet: assign the name in a statement before it
class C:
    a: int = (x := 1)
