# error: 15:15: FieldInfo.cls is a type value, which reflection's step 2 brings
""": FieldInfo.cls is a type value; type[C] values are step 2's."""
from dataclasses import dataclass

from snakehead import reflect


@dataclass
class P:
    x: int = 0


def f(p: P) -> None:
    for fi in reflect.fields(p):
        print(fi.cls is None)
