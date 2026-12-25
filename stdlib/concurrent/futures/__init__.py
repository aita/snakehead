# SPDX-License-Identifier: MIT
"""Execute computations asynchronously using threads.

Snakehead: the package of a program that uses ThreadPoolExecutor. One that uses InterpreterPoolExecutor has
the compiler's, whose Future is another class (compiler/ocaml/src/semantic/pools.ml); ProcessPoolExecutor is not here.
"""

from ._base import (ALL_COMPLETED, FIRST_COMPLETED, FIRST_EXCEPTION, BrokenExecutor, CancelledError, Future,
                    InvalidStateError, as_completed, wait)
from .thread import ThreadPoolExecutor

__all__ = ["FIRST_COMPLETED", "FIRST_EXCEPTION", "ALL_COMPLETED", "CancelledError", "InvalidStateError",
           "BrokenExecutor", "Future", "wait", "as_completed", "ThreadPoolExecutor"]
