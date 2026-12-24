from dy import Base
class Sub(Base):
    def __exit__(self, t: object, v: object, tb: object) -> object:
        print("sub", isinstance(v, ValueError))
        return super().__exit__(t, v, tb)
class Plain(Base):
    pass
def go(b: Base) -> str:
    with b:
        raise ValueError("x")
    return "swallowed"
print(go(Sub(1)), go(Plain("y")))
try:
    go(Sub(0))
except ValueError as e:
    print("out", e)
