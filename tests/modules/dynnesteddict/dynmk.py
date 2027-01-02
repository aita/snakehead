# snakehead: mode=python
from typing import Any


def make() -> dict[str, Any]:
    d = {}
    d["s"] = {}
    d["s"]["n"] = 3
    d["l"] = [1, {"k": [2]}]
    return d


def other() -> Any:
    return {1: "a", "b": 2}
