# error: 7:9: a generator or async function nested in a method is not supported yet: define it at the module's top
from collections.abc import Iterator


class Box:
    def items(self) -> list[int]:
        def g() -> Iterator[int]:
            yield 1
        return [x for x in g()]
