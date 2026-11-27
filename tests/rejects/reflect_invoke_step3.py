# error: 14:12: reflect.invoke() is reflection's step 3 (methods by name): not supported yet
""": methods by name are step 3."""
from typing import Any

from snakehead import reflect


class P:
    def hit(self) -> int:
        return 1


def f(p: P) -> Any:
    return reflect.invoke(p, "hit", [])
