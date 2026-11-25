# error: 10:5: KW_ONLY is given twice
from dataclasses import KW_ONLY, dataclass


@dataclass
class P:
    a: int
    _: KW_ONLY
    b: int
    __: KW_ONLY
    c: int
