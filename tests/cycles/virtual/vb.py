"""A subclass whose m reads K, put in vc.items, then imports va before binding K."""
import vc


class Shown(vc.Item):
    def m(self) -> None:
        print("K is", K)


vc.items.append(Shown())
import va  # noqa: E402,F401

K: int = 5
