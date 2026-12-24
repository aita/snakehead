# error: 9:12: == with a value that may be None asks T.__eq__, which is not known to answer NotImplemented or False for None: not supported yet (begin it with `if not isinstance(other, T): return NotImplemented`)
class T:
    def __eq__(self, other: object) -> bool:
        print("asked")
        return isinstance(other, T)


def f(x: T | None) -> bool:
    return x == T()


print(f(None))
