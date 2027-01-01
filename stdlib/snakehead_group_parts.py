# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""What snakehead_groups.py, which is dynamic code, has typed code do: the parts of an exception group the runtime holds."""

from typing import Callable

from snakehead.pragma import cpp

# snakehead_groups' function for rest_of(), once a program has groups: a module that only meets them does without its code
_rest: list[Callable[[BaseException, Callable[[BaseException], bool]], BaseException | None]] = []


@cpp("snakehead::group_begin", raises=False, allocates="allocates a list")
def _begin(group: BaseException, message: str, /) -> None:
    """The group's message, for the report of an uncaught one."""
    ...


@cpp("snakehead::group_add", raises=False, allocates="lengthens a list")
def _add(group: BaseException, item: BaseException, /) -> None:
    """One more of the group's exceptions, for the same."""
    ...


@cpp("snakehead::handle_now", raises=False, allocates=None)
def handle(exc: BaseException, /) -> None:
    """The exception being handled, until the end of the except clause this is called in."""
    ...


@cpp("snakehead::handling", raises=False, allocates=None)
def handled() -> BaseException | None:
    """The exception being handled."""
    ...


@cpp("snakehead::group_size", raises=False, allocates=None)
def group_size(exc: BaseException, /) -> int:
    """How many exceptions the group exc has; -1 for an exception that is no group."""
    ...


def set_rest(f: Callable[[BaseException, Callable[[BaseException], bool]], BaseException | None]) -> None:
    if not _rest:
        _rest.append(f)


def rest_of(group: BaseException, taken: Callable[[BaseException], bool]) -> BaseException | None:
    """What group.split(taken) leaves."""
    return _rest[0](group, taken)


def as_tuple(group: BaseException, message: str, items: list[BaseException]) -> tuple[BaseException, ...]:
    _begin(group, message)
    for item in items:
        _add(group, item)
    return tuple(items)


@cpp("snakehead::copy_metadata", raises=False, allocates="allocates a list")
def copy_metadata(old: BaseException, new: BaseException, /) -> None:
    """What a part of a group keeps of it: its traceback, context, cause and notes (CPython's exceptiongroup_subset)."""
    ...


@cpp("snakehead::same_metadata", raises=False, allocates=None)
def same_metadata(a: BaseException, b: BaseException, /) -> bool:
    """Whether a has the very ones of b: it was raised again, not raised anew (is_same_exception_metadata)."""
    ...
