# SPDX-License-Identifier: MIT
"""Containers without a hint and with one, whose types stay what they are (plugins/strict_plug.py)."""
names = ["a"]
table = {"a": 1}
hinted: list[int] = [1]


class Store:
    def __init__(self) -> None:
        self.items = [1]


store = Store()


def show() -> str:
    return f"{names} {table} {hinted} {store.items}"
