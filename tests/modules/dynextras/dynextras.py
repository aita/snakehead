# SPDX-License-Identifier: MIT
# vars(), hasattr() and getattr() of an object of dynamic code's class, in typed code: the attributes it
# was given after its __init__, by setattr() or an assignment, are among them
from made import Base, Empty, base, empty, sub


def show(o: Base) -> None:
    for k, v in vars(o).items():
        print(k, v is None, isinstance(v, int), end="; ")
    print()
    for name in ["a", "b", "k", "m", "p", "zed", "none", "q", "nope"]:
        print(name, hasattr(o, name), end="; ")
        if name != "m":
            print(getattr(o, name, None) is None, end="; ")
    print()


def main() -> None:
    e = empty()
    if isinstance(e, Empty):
        for k in vars(e):
            print(k)
        for v in vars(e).values():
            print(isinstance(v, int))
    for o in [base(False), base(True), sub()]:
        if isinstance(o, Base):
            show(o)
    b = base(True)
    if isinstance(b, Base):
        n = getattr(b, "ze" + "d")
        if isinstance(n, list):
            print(len(n))
        try:
            print(getattr(b, "no" + "pe") is None)
        except AttributeError as err:
            print(err)


main()
