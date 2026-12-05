# expect-helper
"""Derives from bslt_a.Shape while bslt_a is still at its import of bslt_b."""
import bslt_a


class Square(bslt_a.Shape):
    def sides(self) -> int:
        return 4


print(Square().sides())
