# error: 10:5: Cannot assign to final name "K" (declared in base class "A")
"""A subclass cannot give a Final another value (mypy: Cannot assign to final name)."""
from typing import Final


class A:
    K: Final = 3

class B(A):
    K = 4


print(B.K)
