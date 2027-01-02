# snakehead: mode=python
"""An except clause unbinds its `as` name at its end, also where it was a local already: a read
after the clause, after a loop holding it, in a handler around it, raises UnboundLocalError."""


def after_clause():
    e = 1
    try:
        raise ValueError("b")
    except ValueError as e:
        print("caught", e)
    try:
        print(e)
    except UnboundLocalError as x:
        print("unbound:", x)


def in_loop():
    e = 1
    for i in range(3):
        try:
            print(i, e)
        except UnboundLocalError as x:
            print("unbound:", x)
        try:
            if i == 1:
                continue
            raise ValueError(str(i))
        except ValueError as e:
            if i == 2:
                break
    return i


def left_by_raise():
    e = 1
    try:
        try:
            raise ValueError("b")
        except ValueError as e:
            raise KeyError("k")
    except KeyError:
        try:
            print(e)
        except UnboundLocalError as x:
            print("unbound:", x)


def not_run():
    e = 1
    try:
        pass
    except ValueError as e:
        pass
    return e


after_clause()
print(in_loop())
left_by_raise()
print(not_run())
