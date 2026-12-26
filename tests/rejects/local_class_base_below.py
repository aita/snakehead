# error: 3:13: the class C, defined in a function, has the base Base, which the module defines after the function: not supported yet (define it in the module)
def f() -> int:
    class C(Base):
        pass

    return C().one()


class Base:
    def one(self) -> int:
        return 1


print(f())
