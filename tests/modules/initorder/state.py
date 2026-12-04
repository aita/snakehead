"""What flaky.py's top has tried (tests/modules/initorder)."""


class Flaky(Exception):
    pass


TRIES: list[int] = []
