# error: 2:3: an assignment expression (:=) in a decorator is not supported yet: assign the name in a statement before it
@(d := lambda f: f)
def main() -> None:
    pass
