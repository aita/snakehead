def raiser(t: type[ValueError], msg: str) -> ValueError:
    return t(msg)
print(repr(raiser(ValueError, "a")))
class E(ValueError): pass
print(repr(raiser(E, "a")))
