# snakehead: mode=python
"""A local that may be unbound, in functions called with values of two types: each call raises UnboundLocalError."""


def maybe(x, bind):
    if bind:
        y = x
    try:
        return y
    except UnboundLocalError as e:
        return str(e)


def last(xs):
    for x in xs:
        found = x
    try:
        return found
    except UnboundLocalError:
        return "none"


class Box:
    def pick(self, x, bind):
        if bind:
            y = [x]
        try:
            return y
        except UnboundLocalError:
            return x


def alone(bind):
    if bind:
        y = 1
    try:
        y
    except UnboundLocalError:
        return "a name alone is read"
    return "bound"


print(alone(False), alone(True))
print(maybe(1, False), maybe("a", False), maybe(1, True), maybe("a", True))
print(last([1, 2]), last(["a"]), last([1][:0]), last(["a"][:0]))
print(Box().pick(1, False), Box().pick("a", False), Box().pick(1, True), Box().pick("a", True))
