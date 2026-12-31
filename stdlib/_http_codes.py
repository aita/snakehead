# SPDX-License-Identifier: MIT
"""HTTPStatus for the modules of http that are dynamic code: its members by their numbers. Not a module of CPython's."""

from http import HTTPStatus

__all__ = ["description_of", "member_of", "phrase_of"]


def member_of(code: int) -> HTTPStatus:
    return HTTPStatus(code)


def phrase_of(code: int) -> str:
    return HTTPStatus(code).phrase


def description_of(code: int) -> str:
    return HTTPStatus(code).description
