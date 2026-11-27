"""A base whose __init__ a subclass's may skip (item 6), read every way but a plain read of
a field not set (those stops are in tests/expect/init): each object answers from its own set
bits, so an object whose __init__ ran reads as any other.

- hasattr() and getattr() with a literal name and a default: False and the default where the
  field is not set yet, True and the field where it is (also for a field only a subclass has);
- computed names: getattr() of a field of a properly built base object, setattr() of a field
  not set yet (then read directly), hasattr() and getattr() with a default of one not set;
- vars() of a properly built base object (its class is complete for its own objects)."""


class Base:
    def __init__(self, n: int) -> None:
        self.n = n
        self.label = "b"


class Lazy(Base):
    def __init__(self, ready: bool) -> None:
        self.ready = ready
        if ready:
            super().__init__(4)


class Late(Base):
    def __init__(self, k: int) -> None:
        super().__init__(k)
        if k > 0:
            return
        self.extra = 7


def main() -> None:
    a = Lazy(True)
    b = Lazy(False)
    print(hasattr(a, "n"), hasattr(b, "n"), hasattr(b, "ready"), hasattr(b, "label"))
    print(getattr(a, "n", -1), getattr(b, "n", -1), getattr(b, "label", "none"))
    b.label = "direct"
    print(hasattr(b, "label"), getattr(b, "label", "none"))
    x: Base = Late(1)
    y: Base = Late(0)
    print(hasattr(x, "extra"), hasattr(y, "extra"), getattr(x, "extra", -1), getattr(y, "extra", -1))
    # computed names
    name = "la" + "bel"
    ok = Base(1)
    v = getattr(ok, name)
    if isinstance(v, str):
        print(v)
    for k, w in vars(ok).items():
        print(k)
    c = Lazy(False)
    u = getattr(c, "n" + "", -1)
    if isinstance(u, int):
        print(hasattr(c, name), u)
    setattr(c, "n", 9)
    print(c.n, hasattr(c, "n"))
    setattr(c, name, "dyn")
    print(c.label, hasattr(c, "label"))


if __name__ == "__main__":
    main()
