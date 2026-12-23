# error: 14:12: reflect.invoke() is not supported: read the method with reflect.method() and call it
""": reflect.invoke() is not part of the design: a method is read by name with reflect.method()."""
from typing import Any

from snakehead import reflect


class P:
    def hit(self) -> int:
        return 1


def f(p: P) -> Any:
    return reflect.invoke(p, "hit", [])
