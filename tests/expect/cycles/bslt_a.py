# expect-helper
"""Imports bslt_b before it defines Shape."""
import bslt_b  # noqa: F401


class Shape:
    def sides(self) -> int:
        return 0
