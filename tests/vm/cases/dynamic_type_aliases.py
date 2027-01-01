# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Names of types made of typing's forms, read by hints alone; typing.cast."""
import typing
from typing import Dict, List, Optional, Union, Literal, Callable, cast, TypeVar
Table = Dict[str, List[int]]
F = TypeVar("F", bound=Callable)
Deco = Union[Callable[..., F], int]
Mode = Literal["a", "b"]
Part = Union[int, Optional[str]]
Rows = typing.List[typing.Tuple[str, Table]]
def f(t: Table, m: Mode = "a", d: Optional[Deco] = None) -> Rows:
    r: Rows = [(m, t)]
    return r
def g(x: Part): return isinstance(x, int)
print(f({"a": [1]}), g(1), cast(Table, 5), cast("Table", 6))
