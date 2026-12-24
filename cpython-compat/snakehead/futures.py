# SPDX-License-Identifier: MIT
"""The jobs of a Snakehead program under CPython (SPEC.md 5.3, J1 and J2):
``concurrent.futures.InterpreterPoolExecutor`` as Snakehead runs it, on threads.

The implementation is ``snakehead/_futures.py`` (whose docstring says what it does), which
_startup.py loads by its path; this module gives it its public name, with the Future its submit
gives. Compiled, ``from snakehead.futures import InterpreterPoolExecutor, Future`` is the same as
``from concurrent.futures import ...``.
"""
from __future__ import annotations

from concurrent.futures import Future

from snakehead._futures import InterpreterPoolExecutor, default_max_workers, install

__all__ = ["Future", "InterpreterPoolExecutor", "default_max_workers", "install"]
