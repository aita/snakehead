"""Base classes whose constants another module's subclasses give other values."""
from typing import ClassVar, Final


def table() -> dict[str, int]:
    print("table made")
    return {"base": 1}


class Plugin:
    name = "base"
    priority = 0
    tags: ClassVar[list[str]] = []
    lookup = table()
    VERSION: Final = 3
    only_here = ["a", "b"]

    def line(self) -> str:
        return f"{self.name}:{self.priority}:{self.tags}:{len(self.lookup)}:{self.VERSION}:{self.only_here}"

    @classmethod
    def key(cls) -> str:
        return cls.name.upper() + str(cls.priority)
