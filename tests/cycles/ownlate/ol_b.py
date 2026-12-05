"""Makes an S, whose m reads K, before importing ol_a and binding K."""


class S:
    def m(self) -> None:
        print("K is", K)


s: S = S()
import ol_a  # noqa: E402,F401

K: int = 5
s.m()
