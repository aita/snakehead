import app

from .deep import helper

tag: str = app.name + helper(1)


class R:
    def __init__(self) -> None:
        self.s = app.suffix("r")


def run() -> str:
    from . import core

    return R().s + core.tag
