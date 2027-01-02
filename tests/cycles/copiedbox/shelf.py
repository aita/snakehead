# snakehead: mode=python
"""Imports nothing: Shelf.put has a copy for each type it is given, one of them strengths.Strength."""


class Entry:
    def __init__(self, key, value):
        self.key = key
        self.value = value


class Shelf:
    def __init__(self):
        self.items = [None] * 4

    def put(self, key, value):
        self.items[key] = Entry(key, value)

    def at(self, key):
        e = self.items[key]
        return None if e is None else e.value
