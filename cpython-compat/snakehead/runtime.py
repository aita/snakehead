# SPDX-License-Identifier: MIT
"""snakehead.runtime: what a running program asks of Snakehead's runtime.

- `third_party_notices()`: the third-party notices a program carries, for a credits screen.
  Compiled, the text of the THIRD-PARTY-NOTICES.txt that snakehead build writes beside the
  program (the runtime's and the standard modules' notices, then what the program's hosts
  added); here, under CPython, the Snakehead part alone (the copy
  beside this file).
"""
from __future__ import annotations

import os

__all__ = ["third_party_notices"]


def third_party_notices() -> str:
    """The third-party notices of Snakehead's runtime and standard modules (licenses/notices.toml).

    A compiled program returns its whole THIRD-PARTY-NOTICES.txt, with what its hosts added."""
    with open(os.path.join(os.path.dirname(__file__), "THIRD-PARTY-NOTICES.txt"), encoding="utf-8") as f:
        return f.read()
