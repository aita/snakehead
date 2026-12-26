# error: 4:5: TypeVar("T") has infer_variance beside a variance
from typing import TypeVar

T = TypeVar("T", covariant=True, infer_variance=True)
