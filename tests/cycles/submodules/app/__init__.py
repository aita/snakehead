"""A package that imports its own submodules by `from . import`, each of which imports it."""

print("init starts")
name: str = "app"
from . import core as core
from .core import run as run

print("init ends", core.tag)


def suffix(s: str) -> str:
    return s + "!" + name
