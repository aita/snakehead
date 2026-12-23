# SPDX-License-Identifier: MIT
"""The jobs of a Snakehead program under CPython (SPEC.md 5.3, J1 and J2):
``concurrent.futures.InterpreterPoolExecutor`` as Snakehead runs it, on threads.

The implementation is ``cpython-compat/_snakehead_futures.py`` (whose docstring says what it
does), under a private top-level name that sitecustomize.py loads by its path; this module gives
it the support package's name.
"""
from __future__ import annotations

from _snakehead_futures import InterpreterPoolExecutor, default_max_workers, install

__all__ = ["InterpreterPoolExecutor", "default_max_workers", "install"]
