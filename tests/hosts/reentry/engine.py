"""The mock engine's side for the driver under CPython (host.cppm's frame,
faults and first_fault, which script code does not see)."""
from __future__ import annotations

from host import Node


class HostFaulted(Exception):
    """The script call was abandoned after a fault the host already reported."""


_faults = 0
_first_fault = ""


def report(e: BaseException, where: str) -> None:
    global _faults, _first_fault
    _faults += 1
    if not _first_fault:
        _first_fault = f"{type(e).__name__} in {where}"


def frame(movers: list[Node], dt: float) -> None:
    for n in movers:
        try:
            n.update(dt)
        except HostFaulted:
            pass
        except IndexError as e:
            report(e, "update")


def faults() -> int:
    return _faults


def first_fault() -> str:
    return _first_fault
