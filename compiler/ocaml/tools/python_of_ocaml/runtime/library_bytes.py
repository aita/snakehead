# SPDX-License-Identifier: MIT
"""In place of the compiler's Driver.Library_bytes, the files of the standard modules' trees: there are none, and each module is loaded
with each program (Semantic.Library_store.reads stays false)."""
from __future__ import annotations

from ocaml_rt import Failure
from semantic import library_store


def on() -> None:
    pass


def put[K, B](path: bytes, f: library_store.File[K, B]) -> None:
    raise Failure(path + b": this compiler makes no files of the standard modules")
