"""The mock engine's API for script code under CPython: what host.pyi describes.

The driver's side (the frame loop, the fault count) is engine.py.
"""
from __future__ import annotations

import engine


class Node:
    """A node the engine updates every frame."""

    def update(self, dt: float) -> None:
        pass

    def on_bounce(self) -> None:
        pass


def emit(node: Node) -> None:
    """Calls node.on_bounce() as emitting a signal would; a fault there is reported
    by the host and abandons the script call that emitted."""
    try:
        node.on_bounce()
    except IndexError as e:
        engine.report(e, "on_bounce")
        raise engine.HostFaulted() from None
