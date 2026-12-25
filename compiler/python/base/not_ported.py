# SPDX-License-Identifier: MIT
"""What a port raises where it does not do yet what the OCaml does."""

from __future__ import annotations


class NotPorted(Exception):
    """What this port does not generate yet: never a guess."""

    def __init__(self, what: str) -> None:
        super().__init__(what)
        self.what = what
